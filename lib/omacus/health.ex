defmodule Omacus.Health do
  @moduledoc """
  Whether the service can reach its router. Watchers get the current value and
  then a `{:health, value}` message for each change.
  """
  use GenServer
  require Logger

  # Together these keep `ready` well within the 30 seconds the contract allows.
  @interval 10_000
  @limit 5_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Follow the health until the calling process ends."
  def watch, do: GenServer.call(__MODULE__, :watch)

  @impl true
  def init(opts) do
    state = %{
      check: Keyword.fetch!(opts, :check),
      interval: Keyword.get(opts, :interval, @interval),
      limit: Keyword.get(opts, :limit, @limit),
      result: nil,
      running: nil,
      watchers: MapSet.new()
    }

    {:ok, state, {:continue, :check}}
  end

  @impl true
  def handle_continue(:check, state), do: {:noreply, check(state)}

  @impl true
  def handle_call(:watch, {pid, _}, state) do
    Process.monitor(pid)
    {:reply, health(state.result), update_in(state.watchers, &MapSet.put(&1, pid))}
  end

  @impl true
  def handle_info(:check, state), do: {:noreply, check(state)}

  def handle_info({:late, pid}, %{running: {pid, ref}} = state) do
    Process.demonitor(ref, [:flush])
    Process.exit(pid, :kill)
    {:noreply, finish(state, {:error, :no_answer})}
  end

  def handle_info({:late, _}, state), do: {:noreply, state}

  def handle_info({:DOWN, ref, :process, pid, reason}, %{running: {pid, ref}} = state) do
    result = with {:checked, result} <- reason, do: result
    {:noreply, finish(state, if(result == :ok, do: :ok, else: error(result)))}
  end

  def handle_info({:DOWN, _, :process, pid, _}, state),
    do: {:noreply, update_in(state.watchers, &MapSet.delete(&1, pid))}

  # The check runs on its own, so one that hangs cannot delay a client.
  defp check(state) do
    fun = state.check
    {pid, ref} = spawn_monitor(fn -> exit({:checked, fun.()}) end)
    Process.send_after(self(), {:late, pid}, state.limit)
    %{state | running: {pid, ref}}
  end

  defp finish(state, result) do
    Process.send_after(self(), :check, state.interval)
    if result != state.result, do: log(result)
    health = health(result)

    if health != health(state.result),
      do: Enum.each(state.watchers, &send(&1, {:health, health}))

    %{state | result: result, running: nil}
  end

  defp error({:error, reason}) when is_atom(reason), do: {:error, reason}
  defp error(_), do: {:error, :check_failed}

  defp log(:ok), do: Logger.info("The ExOS router is ready")
  defp log({:error, reason}), do: Logger.warning("The ExOS router is not usable: #{reason}")

  defp health(nil), do: "starting"
  defp health(:ok), do: "ready"
  defp health({:error, _}), do: "failed"
end

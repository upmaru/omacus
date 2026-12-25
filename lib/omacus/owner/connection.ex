defmodule Omacus.Owner.Connection do
  @moduledoc """
  One verified owner connection: greet, wait for `watch`, then send the status
  on every change and at least every 10 seconds.
  """
  alias Omacus.Health
  alias Omacus.Owner.Protocol

  @version Mix.Project.config()[:version]

  @doc "Serve the connection until either side closes it. The caller owns the socket."
  def run(socket, opts) do
    times = %{
      request: Keyword.get(opts, :request_timeout, 10_000),
      stall: Keyword.get(opts, :stall_timeout, 30_000),
      repeat: Keyword.get(opts, :repeat, 10_000)
    }

    # Keep little in the kernel, so a slow reader does not work through old statuses.
    _ = :socket.setopt(socket, {:socket, :sndbuf}, 4_096)

    with :ok <- send_line(socket, Protocol.hello(@version), times),
         :watch <- request(socket, "", now() + times.request) do
      state = %{socket: socket, target: opts[:target], times: times, health: Health.watch()}
      state |> Map.merge(%{timer: nil, input: nil}) |> listen() |> report()
    else
      :bad_request -> send_line(socket, Protocol.error(:bad_request), times)
      _ -> :closed
    end

    :socket.close(socket)
  end

  defp request(socket, buffer, deadline) do
    with {:ok, data} <- :socket.recv(socket, 0, max(deadline - now(), 0)) do
      buffer = buffer <> data

      case Protocol.split(buffer) do
        {:line, line, ""} -> Protocol.request(line)
        :more -> request(socket, buffer, deadline)
        # Too long, or more than the one request.
        _ -> :bad_request
      end
    end
  end

  # Send the status, then wait for something to happen.
  defp report({:ended, result}), do: result

  defp report(state) do
    if state.timer, do: Process.cancel_timer(state.timer)

    case send_line(state.socket, Protocol.status(state.target, state.health), state.times) do
      :ok ->
        wait(%{state | timer: Process.send_after(self(), :repeat, state.times.repeat)})

      _ ->
        :closed
    end
  end

  defp wait(state) do
    input = state.input

    receive do
      {:health, health} ->
        report(%{state | health: latest(health)})

      :repeat ->
        report(%{state | health: latest(state.health)})

      {:"$socket", _, :select, ^input} ->
        with %{} = state <- listen(state), do: wait(state)

      {:"$socket", _, :abort, _} ->
        :closed
    end
  end

  # A blocked send leaves later changes in the mailbox. Only the last one counts.
  defp latest(health) do
    receive do
      {:health, newer} -> latest(newer)
    after
      0 -> health
    end
  end

  # After `watch` the client has nothing more to say. Notice if it does, or leaves.
  defp listen(state) do
    case :socket.recv(state.socket, 0, :nowait) do
      {:select, {:select_info, _, ref}} ->
        %{state | input: ref}

      {:ok, _} ->
        send_line(state.socket, Protocol.error(:bad_request), state.times)
        {:ended, :bad_request}

      _ ->
        {:ended, :closed}
    end
  end

  defp send_line(socket, line, times),
    do: :socket.send(socket, IO.iodata_to_binary(line), times.stall)

  defp now, do: System.monotonic_time(:millisecond)
end

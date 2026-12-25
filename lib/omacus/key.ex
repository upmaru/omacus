defmodule Omacus.Key do
  @moduledoc """
  Makes the installation key once setup has finished, and publishes its public part.

  The service starts before setup writes that it finished, so this looks again until it
  finds that. An unfinished setup never has a key, so undoing one never removes one.
  Without a key the rest of the service runs as before. The rules are in
  `docs/installation-key.md`.
  """
  use GenServer
  require Logger
  alias Omacus.Install
  alias Omacus.Key.{Export, Store}
  alias Omacus.Setup.Record

  @again 2_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    # What an earlier service published may not be true any more.
    File.rm(export(opts))
    {:ok, opts, {:continue, :look}}
  end

  @impl true
  def handle_continue(:look, opts) do
    if not finished?(opts), do: Logger.info("Setup has not finished, so there is no key yet")
    look(opts)
  end

  @impl true
  def handle_info(:look, opts), do: look(opts)
  def handle_info(_, opts), do: {:noreply, opts}

  @impl true
  def terminate(_reason, opts), do: File.rm(export(opts))

  defp look(opts) do
    if finished?(opts),
      do: open(opts),
      else: Process.send_after(self(), :look, Keyword.get(opts, :again, @again))

    {:noreply, opts}
  end

  defp finished?(opts),
    do: Record.complete?(opts[:record] || Install.record(), opts[:writer] || 0)

  # Nothing is tried again after a failure. Somebody has to look at it first.
  defp open(opts) do
    with {:ok, public} <- Store.open(opts[:state] || Install.state()),
         :ok <- publish(public, opts) do
      Logger.info("The installation key is #{Export.key_id(public)}")
    else
      {:error, why} -> Logger.error("There is no installation key to use: #{why}")
    end
  end

  defp publish(public, opts) do
    if opts[:domain] do
      Export.write(export(opts), Export.document(opts[:target], opts[:domain], public))
    else
      Logger.warning("The configuration has no routing domain, so the key is not published")
    end
  end

  defp export(opts), do: Export.path(opts[:directory] || Install.runtime())
end

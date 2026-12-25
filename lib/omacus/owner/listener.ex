defmodule Omacus.Owner.Listener do
  @moduledoc """
  Publishes the owner socket and lets only the owner's account in.

  The service calls `listen()` itself. A client recognizes it by the account
  that did, which with systemd socket activation would be root.
  """
  use GenServer
  require Logger
  alias Omacus.{Local, Owner}

  @directory "/run/omacus"

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    directory = Keyword.get(opts, :directory, @directory)
    path = Path.join(directory, "owner.sock")

    if Local.directory?(directory, [Local.own_uid()]) do
      socket = publish(path)
      spawn_link(fn -> accept(socket, opts) end)
      {:ok, %{socket: socket, path: path}}
    else
      {:stop, "#{directory} must be a directory that only the service can change"}
    end
  end

  @impl true
  def handle_info({:EXIT, _, reason}, state), do: {:stop, reason, state}

  @impl true
  def terminate(_reason, state) do
    File.rm(state.path)
    :socket.close(state.socket)
  end

  # The socket gets its final name only once it accepts connections.
  defp publish(path) do
    new = path <> ".new"
    File.rm(new)
    {:ok, socket} = :socket.open(:local, :stream, :default)
    :ok = :socket.bind(socket, %{family: :local, path: new})
    # Everyone may connect, and everyone but the owner is refused.
    File.chmod!(new, 0o666)
    :ok = :socket.listen(socket, 64)
    File.rename!(new, path)
    socket
  end

  defp accept(listener, opts) do
    case :socket.accept(listener) do
      {:ok, socket} ->
        admit(socket, opts)
        accept(listener, opts)

      {:error, :closed} ->
        :ok

      {:error, reason} ->
        # For example too many open files. Waiting lets others finish.
        Logger.warning("Cannot accept an owner connection: #{inspect(reason)}")
        Process.sleep(100)
        accept(listener, opts)
    end
  end

  defp admit(socket, opts) do
    if Local.peer_uid(socket) == {:ok, opts[:owner_uid]} do
      serve(socket, opts)
    else
      # Never wait for someone who will be refused anyway.
      :socket.send(socket, IO.iodata_to_binary(Owner.Protocol.error(:refused)), :nowait)
      :socket.close(socket)
    end
  end

  defp serve(socket, opts) do
    run = fn ->
      receive do
        :ready -> Owner.Connection.run(socket, opts)
      end
    end

    with {:ok, pid} <- Task.Supervisor.start_child(Owner.Connections, run),
         :ok <- :socket.setopt(socket, {:otp, :controlling_process}, pid) do
      send(pid, :ready)
    else
      # 16 connections are open, or this one has already ended.
      _ -> :socket.close(socket)
    end
  end
end

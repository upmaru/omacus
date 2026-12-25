defmodule Omacus.Fixture do
  @moduledoc """
  Sockets for tests. Every account here is the one running the tests, so
  separate accounts are covered by `test/accounts.sh` instead.
  """
  alias Omacus.Local

  @doc "A private directory. Its path is short, because socket paths are limited to 107 bytes."
  def directory do
    path = Path.join([File.cwd!(), "_build/s", Base.encode16(:crypto.strong_rand_bytes(4))])
    File.mkdir_p!(path)
    File.chmod!(path, 0o755)
    ExUnit.Callbacks.on_exit(fn -> File.rm_rf!(path) end)
    path
  end

  def listen(path) do
    {:ok, socket} = :socket.open(:local, :stream, :default)
    :ok = :socket.bind(socket, %{family: :local, path: path})
    :ok = :socket.listen(socket)
    socket
  end

  def connect(directory) do
    {:ok, socket} = Local.connect(Path.join(directory, "owner.sock"), 1_000)
    socket
  end

  def send!(socket, text), do: :ok = :socket.send(socket, text, 1_000)

  @doc "The next message as a map, or `:closed`, or `:silent`."
  def next(socket, timeout \\ 1_000, buffer \\ Process.get(:buffer, "")) do
    case :binary.split(buffer, "\n") do
      [line, rest] ->
        Process.put(:buffer, rest)
        JSON.decode!(line)

      [_] ->
        case :socket.recv(socket, 0, timeout) do
          {:ok, data} -> next(socket, timeout, buffer <> data)
          {:error, :timeout} -> :silent
          {:error, _} -> :closed
        end
    end
  end

  @doc "A service that sends `text` to one client and then does `after_send`."
  def service(directory, text, after_send \\ :close) do
    listener = listen(Path.join(directory, "owner.sock"))

    pid =
      spawn_link(fn ->
        {:ok, socket} = :socket.accept(listener)
        :socket.send(socket, text)
        if after_send == :hold, do: Process.sleep(:infinity)
        # Let the client's request arrive before closing.
        :socket.recv(socket, 0, 200)
        :socket.close(socket)
      end)

    :ok = :socket.setopt(listener, {:otp, :controlling_process}, pid)
    pid
  end
end

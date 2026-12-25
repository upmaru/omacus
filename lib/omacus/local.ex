defmodule Omacus.Local do
  @moduledoc "What Linux says about accounts, paths and the other end of a socket."
  import Bitwise

  # Erlang has no name for this option. The numbers are the same on x86-64 and ARM64.
  @sol_socket 1
  @so_peercred 17

  @doc "The user ID at the other end: who connected, or who called `listen()`."
  def peer_uid(socket) do
    case :socket.getopt_native(socket, {@sol_socket, @so_peercred}, 12) do
      {:ok, <<_pid::native-32, uid::native-32, _gid::native-32>>} -> {:ok, uid}
      _ -> :error
    end
  end

  @doc "The effective user ID of this process. The owner of `/proc/self` can differ from it."
  def own_uid do
    [_, uid] = Regex.run(~r/^Uid:\s+\d+\s+(\d+)/m, File.read!("/proc/self/status"))
    String.to_integer(uid)
  end

  @doc "The user ID of a local account."
  def account(name, passwd \\ "/etc/passwd") do
    passwd
    |> File.stream!()
    |> Enum.find_value(:error, fn line ->
      with [^name, _, uid | _] <- String.split(line, ":"), {uid, ""} <- Integer.parse(uid) do
        {:ok, uid}
      else
        _ -> nil
      end
    end)
  end

  @doc "A real directory that belongs to one of `uids` and that no other account can change."
  def directory?(path, uids) do
    case File.lstat(path) do
      {:ok, stat} -> safe_directory?(stat, uids)
      _ -> false
    end
  end

  @doc "The same for file details that were read before."
  def safe_directory?(%{type: type, mode: mode, uid: uid}, uids),
    do: type == :directory and uid in uids and (mode &&& 0o022) == 0

  @doc "A real socket that belongs to `uid`. Anyone may be allowed to connect to it."
  def socket?(path, uid) do
    case File.lstat(path) do
      {:ok, %{uid: ^uid} = stat} -> socket_file?(stat)
      _ -> false
    end
  end

  @doc "Whether file details are those of a socket."
  def socket_file?(%{mode: mode}), do: (mode &&& 0o170000) == 0o140000

  @doc "Every directory above `path` belongs to root or `uid` and is closed to others."
  def parents?(path, uid) do
    path
    |> Path.dirname()
    |> Stream.iterate(&Path.dirname/1)
    |> Enum.reduce_while(true, fn dir, _ ->
      cond do
        not directory?(dir, [0, uid]) -> {:halt, false}
        dir == "/" -> {:halt, true}
        true -> {:cont, true}
      end
    end)
  end

  @doc "Connect to a Unix socket within `timeout` milliseconds."
  def connect(path, timeout) do
    {:ok, socket} = :socket.open(:local, :stream, :default)

    case :socket.connect(socket, %{family: :local, path: path}, timeout) do
      :ok ->
        {:ok, socket}

      {:error, reason} ->
        :socket.close(socket)
        {:error, reason}
    end
  end
end

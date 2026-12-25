defmodule Omacus.Owner.Client do
  @moduledoc """
  Reads the status once, after verifying the service. It never tries another
  endpoint. Options exist for tests. The command passes none.
  """
  alias Omacus.Local
  alias Omacus.Owner.Protocol

  @directory "/run/omacus"
  @account "omacus"
  @timeout 10_000

  @doc """
  Returns `{:ok, target, health}` or `{:error, reason}`, where the reason is
  `:not_set_up`, `:not_running`, `:unverified`, `:refused`, `:unsupported`,
  `:unreadable` or `:lost`.
  """
  def status(opts \\ []) do
    directory = Keyword.get(opts, :directory, @directory)
    path = Path.join(directory, "owner.sock")
    deadline = now() + Keyword.get(opts, :timeout, @timeout)
    own = Keyword.get_lazy(opts, :own_uid, &Local.own_uid/0)

    with {:ok, uid} <- account(opts),
         :ok <- path(directory, path, uid),
         {:ok, socket} <- connect(path, deadline) do
      result = if peer?(socket, uid, own), do: read(socket, deadline), else: {:error, :unverified}
      :socket.close(socket)
      result
    end
  end

  defp account(opts) do
    with :error <- Keyword.get_lazy(opts, :service, fn -> Local.account(@account) end),
         do: {:error, :not_set_up}
  end

  # These find a broken installation early. The peer check proves the identity.
  defp path(directory, path, uid) do
    cond do
      absent?(directory) or absent?(path) -> {:error, :not_running}
      not Local.directory?(directory, [uid]) -> {:error, :unverified}
      not Local.parents?(directory, uid) -> {:error, :unverified}
      not Local.socket?(path, uid) -> {:error, :unverified}
      true -> :ok
    end
  end

  defp absent?(path), do: File.lstat(path) == {:error, :enoent}

  defp connect(path, deadline) do
    case Local.connect(path, left(deadline)) do
      {:ok, socket} -> {:ok, socket}
      {:error, reason} when reason in [:econnrefused, :enoent] -> {:error, :not_running}
      {:error, :eacces} -> {:error, :unverified}
      {:error, _} -> {:error, :lost}
    end
  end

  # Neither root nor this user can be the service, whatever the account list says.
  defp peer?(socket, uid, own),
    do: uid not in [0, own] and Local.peer_uid(socket) == {:ok, uid}

  defp read(socket, deadline) do
    with {:ok, line, rest} <- line(socket, "", deadline),
         :hello <- Protocol.reply(line, :hello),
         :ok <- request(socket, deadline),
         {:ok, line, _} <- line(socket, rest, deadline),
         {:status, target, health} <- Protocol.reply(line, :status) do
      {:ok, target, health}
    else
      {:error, :bad_request} -> {:error, :unreadable}
      {:error, reason} -> {:error, reason}
    end
  end

  defp request(socket, deadline) do
    case :socket.send(socket, IO.iodata_to_binary(Protocol.watch()), left(deadline)) do
      :ok -> :ok
      _ -> {:error, :lost}
    end
  end

  defp line(socket, buffer, deadline) do
    case Protocol.split(buffer) do
      {:line, line, rest} ->
        {:ok, line, rest}

      :too_long ->
        {:error, :unreadable}

      :more ->
        case :socket.recv(socket, 0, left(deadline)) do
          {:ok, data} -> line(socket, buffer <> data, deadline)
          _ -> {:error, :lost}
        end
    end
  end

  defp left(deadline), do: max(deadline - now(), 0)
  defp now, do: System.monotonic_time(:millisecond)
end

defmodule Omacus.Setup.Incus do
  @moduledoc """
  Asks Incus for the names of its projects. That is one request, and it only reads.

  Connecting can start Incus, and with it its networks and instances. So only
  `omacus setup apply` does this, and only after the owner has said yes.
  """
  alias Omacus.Local

  @request "GET /1.0/projects HTTP/1.0\r\nHost: incus\r\n\r\n"
  @limit 1_000_000
  @pause 500

  @doc "Where Incus listens for its administrators."
  def socket, do: "/var/lib/incus/unix.socket"

  @doc """
  Returns `{:ok, names}` or `{:error, text}`. The socket must belong to `uid`, and so
  must the program that listens there. Incus may take a while to start.
  """
  def projects(path, uid, timeout \\ 60_000), do: try_until(path, uid, now() + timeout)

  defp try_until(path, uid, deadline) do
    case ask(path, uid, deadline) do
      :starting ->
        if left(deadline) > @pause,
          do: Process.sleep(@pause) && try_until(path, uid, deadline),
          else: {:error, "it did not finish starting"}

      result ->
        result
    end
  end

  defp ask(path, uid, deadline) do
    with {:path, true} <- {:path, Local.parents?(path, uid) and Local.socket?(path, uid)},
         {:ok, socket} <- Local.connect(path, left(deadline)) do
      reply =
        with {:peer, {:ok, ^uid}} <- {:peer, Local.peer_uid(socket)},
             :ok <- :socket.send(socket, @request, left(deadline)),
             do: read(socket, "", deadline)

      :socket.close(socket)
      answer(reply)
    else
      {:path, false} -> {:error, "#{path} is missing or not safe to use"}
      _ -> {:error, "it did not answer"}
    end
  end

  # HTTP 1.0, so the answer ends with the connection.
  defp read(_, text, _) when byte_size(text) > @limit, do: :unreadable

  defp read(socket, text, deadline) do
    case :socket.recv(socket, 0, left(deadline)) do
      {:ok, data} -> read(socket, text <> data, deadline)
      {:error, :closed} -> {:ok, text}
      _ -> :silent
    end
  end

  defp answer({:ok, ""}), do: {:error, "it did not answer"}

  defp answer({:ok, text}) do
    with [head, body] <- String.split(text, "\r\n\r\n", parts: 2),
         [_, status] <- Regex.run(~r/\AHTTP\/1\.[01] (\d{3})\b/, head) do
      case status do
        "200" -> names(JSON.decode(body))
        "503" -> :starting
        _ -> {:error, "it answered with status #{status}"}
      end
    else
      _ -> unreadable()
    end
  end

  defp answer({:peer, _}), do: {:error, "another account answers in its place"}
  defp answer(:unreadable), do: unreadable()
  defp answer(_), do: {:error, "it did not answer"}

  defp names({:ok, %{"metadata" => [_ | _] = urls}}) do
    names = Enum.map(urls, &name/1)
    if nil in names, do: unreadable(), else: {:ok, names |> Enum.uniq() |> Enum.sort()}
  end

  defp names(_), do: unreadable()

  # Nothing that could disguise what the owner reads. Incus allows more in a name.
  defp name("/1.0/projects/" <> name) do
    with true <- name =~ ~r/\A([^%\/]|%[0-9A-Fa-f]{2})+\z/,
         name = URI.decode(name),
         true <- String.valid?(name) and name =~ ~r/\A[^\p{C}\p{Zl}\p{Zp}]+\z/u,
         do: name,
         else: (_ -> nil)
  end

  defp name(_), do: nil

  defp unreadable, do: {:error, "its answer could not be read"}

  defp now, do: System.monotonic_time(:millisecond)
  defp left(deadline), do: max(deadline - now(), 0)
end

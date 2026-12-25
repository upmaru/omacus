defmodule Omacus.Router do
  @moduledoc """
  Checks the way to ExOS without sending a request. Success does not show that
  a client is paired, that a grant exists or that a signed read would work.
  """
  alias Omacus.Local

  @doc "Check the path, connect, and check who listens there."
  def check(path, uid, timeout \\ 5_000) do
    with {:path, true} <- {:path, Local.parents?(path, uid) and Local.socket?(path, uid)},
         {:connect, {:ok, socket}} <- {:connect, Local.connect(path, timeout)} do
      peer = Local.peer_uid(socket)
      :socket.close(socket)
      if peer == {:ok, uid}, do: :ok, else: {:error, :wrong_peer}
    else
      {:path, false} ->
        if File.exists?(path), do: {:error, :unsafe_path}, else: {:error, :missing}

      {:connect, {:error, _}} ->
        {:error, :no_answer}
    end
  end
end

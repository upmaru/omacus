defmodule Omacus.Config do
  @moduledoc """
  The choices setup recorded: who owns this installation, the selected target,
  its routing domain and the router that serves it. A change needs a restart,
  which also makes every client verify the service again.
  """
  import Bitwise
  alias Omacus.Local

  defstruct [:owner_uid, :target, :router, :domain]

  @doc """
  Read the file written by setup. `own_uid` is the account the service runs as.
  Only `writer` may be able to change the file, which is root outside of tests.
  """
  def load(path, own_uid, writer \\ 0) do
    with :ok <- private(path, writer),
         {:ok, text} <- read(path),
         {:ok, doc} <- decode(text) do
      build(doc, own_uid)
    end
  end

  # Whoever can write this file decides who the owner is.
  defp private(path, writer) do
    case File.lstat(path) do
      {:ok, %{type: :regular, mode: mode, uid: ^writer}} when (mode &&& 0o022) == 0 ->
        if Local.parents?(path, writer),
          do: :ok,
          else: {:error, "other accounts can replace it"}

      {:ok, %{type: :regular}} ->
        {:error, "other accounts can change it"}

      {:ok, _} ->
        {:error, "not a regular file"}

      {:error, reason} ->
        {:error, :file.format_error(reason)}
    end
  end

  defp read(path) do
    with {:error, reason} <- File.read(path), do: {:error, :file.format_error(reason)}
  end

  defp decode(text) do
    case JSON.decode(text) do
      {:ok, %{"version" => 1} = doc} -> {:ok, doc}
      {:ok, _} -> {:error, "version must be 1"}
      {:error, _} -> {:error, "not valid JSON"}
    end
  end

  @doc "The rules for a decoded file. Setup applies them before there is an own account."
  def build(doc, own_uid) do
    owner = doc["owner_uid"]
    target = doc["target"]
    domain = doc["domain"]

    cond do
      own_uid == 0 ->
        {:error, "the service must not run as root"}

      not uid?(owner) or owner in [0, own_uid] ->
        {:error, "owner_uid must be an ordinary account other than the service's own"}

      is_nil(target) ->
        {:ok, %__MODULE__{owner_uid: owner}}

      not Omacus.Owner.Protocol.target?(target) ->
        {:error, "target is not an ExOS host ID"}

      # Only publishing the key needs it.
      not (is_nil(domain) or domain?(domain)) ->
        {:error, "domain is not an ExOS routing domain"}

      true ->
        with {:ok, router} <- router(doc["router"]) do
          {:ok, %__MODULE__{owner_uid: owner, target: target, router: router, domain: domain}}
        end
    end
  end

  @doc "Whether ExOS accepts this as its routing domain."
  def domain?(domain) do
    label = "[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?"

    is_binary(domain) and byte_size(domain) <= 253 and
      domain =~ ~r/\A#{label}(\.#{label})*\z/
  end

  defp router(%{"socket" => "/" <> _ = path, "uid" => uid}) when is_integer(uid) and uid >= 0,
    do: {:ok, %{socket: path, uid: uid}}

  defp router(_), do: {:error, "router needs an absolute socket path and a uid"}

  defp uid?(uid), do: is_integer(uid) and uid >= 0
end

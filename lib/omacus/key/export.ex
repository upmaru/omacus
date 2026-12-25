defmodule Omacus.Key.Export do
  @moduledoc """
  The public part of the installation key, for whoever runs ExOS. The document is a
  version 1 seed of ExOS with one gateway, and both ends apply the rules of ExOS to it.
  """
  import Bitwise
  alias Omacus.{Config, Install, Local}
  alias Omacus.Owner.Protocol

  @gateway "omacus"
  # Of one key in raw form and as text, which are the sizes ExOS accepts.
  @raw 1_952
  @text 2_603
  @max 8_192

  def path(directory), do: Path.join(directory, "installation-key.json")

  @doc "Another key always has another ID, since ExOS must never see one used again."
  def key_id(public) do
    <<start::binary-8, _::binary>> = :crypto.hash(:sha256, public)
    "k-" <> Base.encode16(start, case: :lower)
  end

  def document(target, domain, public) do
    key = %{"key_id" => key_id(public), "public_key" => Base.url_encode64(public, padding: false)}

    %{
      "version" => 1,
      "host_id" => target,
      "domain" => domain,
      "targets" => [target],
      "gateways" => [%{"id" => @gateway, "keys" => [key]}]
    }
  end

  @doc "Every local account can read this, and only the service can change it."
  def write(path, document) do
    new = path <> ".new"
    File.rm(new)

    with :ok <- File.write(new, JSON.encode!(document) <> "\n", [:exclusive]),
         :ok <- File.chmod(new, 0o644),
         :ok <- File.rename(new, path) do
      :ok
    else
      {:error, reason} -> {:error, "#{path}: #{:file.format_error(reason)}"}
    end
  end

  @doc """
  Reads what the service published. Returns `{:ok, document}` or `{:error, reason}`, where
  the reason is `:not_set_up`, `:not_running`, `:no_key`, `:unverified` or `:unreadable`.
  Options exist for tests.
  """
  def read(opts \\ []) do
    directory = Keyword.get(opts, :directory, Install.runtime())
    path = path(directory)

    with {:ok, uid} <- account(opts),
         :ok <- ours(directory, path, uid),
         {:ok, text} <- content(path),
         do: parse(text)
  end

  defp account(opts) do
    case Keyword.get_lazy(opts, :service, fn -> Local.account(Install.account()) end) do
      :error -> {:error, :not_set_up}
      # Root is never the service, whatever the account list says.
      {:ok, 0} -> {:error, :unverified}
      found -> found
    end
  end

  defp ours(directory, path, uid) do
    cond do
      absent?(directory) -> {:error, :not_running}
      not Local.directory?(directory, [uid]) -> {:error, :unverified}
      not Local.parents?(directory, uid) -> {:error, :unverified}
      absent?(path) -> {:error, :no_key}
      not file?(File.lstat(path), uid) -> {:error, :unverified}
      true -> :ok
    end
  end

  defp file?({:ok, %{type: :regular, uid: uid, mode: mode}}, uid), do: (mode &&& 0o022) == 0
  defp file?(_, _), do: false

  defp absent?(path), do: File.lstat(path) == {:error, :enoent}

  defp content(path) do
    with {:ok, file} <- :file.open(path, [:read, :raw, :binary]) do
      result = :file.read(file, @max + 1)
      :file.close(file)
      if match?({:ok, text} when byte_size(text) <= @max, result), do: result, else: unreadable()
    else
      {:error, :enoent} -> {:error, :no_key}
      _ -> unreadable()
    end
  end

  @doc "The document made from checked fields only, or `{:error, :unreadable}`."
  def parse(text) do
    with {:ok, %{"version" => 1, "gateways" => [gateway]} = given} <- JSON.decode(text),
         %{"host_id" => host, "domain" => domain, "targets" => [host]} <- given,
         %{"id" => @gateway, "keys" => [%{"public_key" => public}]} <- gateway,
         true <- Protocol.target?(host) and Config.domain?(domain),
         true <- is_binary(public) and byte_size(public) == @text,
         {:ok, <<raw::binary-size(@raw)>>} <- Base.url_decode64(public, padding: false),
         # Nothing else is in it, and nothing is written in another way.
         ^given <- document(host, domain, raw) do
      {:ok, given}
    else
      _ -> unreadable()
    end
  end

  defp unreadable, do: {:error, :unreadable}
end

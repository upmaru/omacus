defmodule Omacus.Setup.Record do
  @moduledoc """
  What a setup created, so that it can be undone after any interruption.

  Only root can write it. Each change is on the disk before setup goes on. An entry
  is added before its resource is made, and has the resource's identity before that
  gets its real name. So whatever carries a real name can be told from something
  that somebody else put there.
  """
  alias Omacus.{Install, Local}
  alias Omacus.Setup.Machine

  @version 1

  @doc "Whether this can name a run."
  def run?(text), do: is_binary(text) and text =~ ~r/\A[0-9a-f]{32}\z/

  def new(plan, run \\ nil) do
    %{
      "version" => @version,
      "omacus" => Install.version(),
      "plan" => plan,
      # Names everything this run makes before it has its real name.
      "run" => run || Base.encode16(:crypto.strong_rand_bytes(16), case: :lower),
      "mark" => Machine.mark(),
      "state" => "unfinished",
      "entries" => []
    }
  end

  @doc "Where a new version is written before it replaces the record."
  def draft, do: Install.record() <> ".new"

  @doc "Starts a record. Fails if there is one. `at` is as in `Omacus.Setup.Apply`."
  def create!(record, at \\ fn _ -> :ok end) do
    write_draft!(record)
    at.(:made)
    Machine.name!(draft(), Install.record(), "file", nil)
    at.(:named)
    :ok = Machine.remove(draft(), "file")
    record
  end

  def save!(record) do
    write_draft!(record)
    Machine.replace!(draft(), Install.record())
    record
  end

  @doc "Adds an entry at the end, or replaces the one with the same name."
  def put(record, %{"name" => name} = entry) do
    entries = record["entries"]

    case Enum.find_index(entries, &(&1["name"] == name)) do
      nil -> %{record | "entries" => entries ++ [entry]}
      index -> %{record | "entries" => List.replace_at(entries, index, entry)}
    end
  end

  def delete(record, name),
    do: %{record | "entries" => Enum.reject(record["entries"], &(&1["name"] == name))}

  def entry(record, name), do: Enum.find(record["entries"], &(&1["name"] == name))

  defp write_draft!(record) do
    Machine.make!(draft(), "file", {0, 0, 0o644}, JSON.encode!(record) <> "\n")
  end

  @doc """
  Returns `{:ok, record}`, `{:error, text}`, `:none`, or `:draft` if a setup was
  interrupted before it had a record, and so before it changed anything else.
  """
  def read do
    path = Install.record()

    case {File.lstat(path), File.lstat(draft())} do
      {{:error, :enoent}, {:error, :enoent}} -> :none
      {{:error, :enoent}, {:ok, stat}} -> if ours?(stat), do: :draft, else: strange(draft())
      {{:ok, stat}, _} -> if ours?(stat), do: decode(File.read(path)), else: strange(path)
      _ -> strange(path)
    end
  end

  @doc "Whether the draft is from this run."
  def draft_of?(run) do
    with {:ok, %{type: :regular}} <- File.lstat(draft()),
         {:ok, text} <- File.read(draft()),
         do: String.contains?(text, run),
         else: (_ -> false)
  end

  @doc """
  Whether setup finished, for the service. Only `writer` may be able to change the record,
  which is root outside of tests.
  """
  def complete?(path \\ Install.record(), writer \\ 0) do
    with {:ok, stat} <- File.lstat(path),
         true <- ours?(stat, path, writer),
         {:ok, %{"state" => "complete"}} <- decode(File.read(path)),
         do: true,
         else: (_ -> false)
  end

  defp ours?(stat, path \\ Install.record(), writer \\ 0) do
    stat.type == :regular and stat.uid == writer and Bitwise.band(stat.mode, 0o022) == 0 and
      Local.parents?(path, writer)
  end

  defp decode({:ok, text}) do
    with {:ok,
          %{
            "version" => @version,
            "run" => run,
            "mark" => mark,
            "state" => _,
            "entries" => entries
          } = record}
         when is_binary(run) and is_binary(mark) and is_list(entries) <- JSON.decode(text),
         true <- Enum.all?(entries, &match?(%{"kind" => _, "name" => _}, &1)),
         do: {:ok, record},
         else: (_ -> strange(Install.record()))
  end

  defp decode(_), do: strange(Install.record())

  defp strange(path), do: {:error, "#{path} is not a record of this version of Omacus."}
end

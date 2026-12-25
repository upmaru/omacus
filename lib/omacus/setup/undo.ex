defmodule Omacus.Setup.Undo do
  @moduledoc """
  Removes what an unfinished setup created, in reverse order, from its record.

  Something is removed only if it is still exactly what setup created. The rest is
  left and named. It can run again at any time, also after it was interrupted.
  """
  alias Omacus.Install
  alias Omacus.Setup.{Machine, Record}

  @doc """
  Returns `:undone`, `:nothing`, `:complete` for a setup that finished, `{:left,
  [{name, why}]}`, or `{:error, text}` when it had to stop. With `:run`, only the setup
  with that name is undone, and `{:not_ours, path}` says that the record is another's.
  """
  def run(opts \\ []) do
    at = Keyword.get(opts, :at, fn _, _ -> :ok end)
    run = opts[:run]

    case Record.read() do
      :none ->
        :nothing

      :draft ->
        if run == nil or Record.draft_of?(run),
          do: with(:ok <- discard(Record.draft()), do: :undone),
          else: {:not_ours, Record.draft()}

      {:ok, %{"run" => other}} when run not in [nil, other] ->
        with :ok <- if(Record.draft_of?(run), do: discard(Record.draft()), else: :ok),
             do: {:not_ours, Install.record()}

      {:ok, %{"state" => "complete"}} ->
        :complete

      {:ok, record} ->
        with :ok <- Machine.settle(record["mark"]),
             :ok <- discard(Record.draft()),
             # From here on, this program's own children count.
             record = record |> Map.put("mark", Machine.mark()) |> know_group() |> save(),
             :ok <- stop(record),
             do: undo(record, at)

      error ->
        error
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  @doc "What setup created and somebody changed since, as `{name, why}`."
  def changes(nil), do: []

  def changes(record) do
    Enum.flat_map(record["entries"], fn
      %{"kind" => "service"} -> []
      %{"kind" => "account"} = entry -> account_change(entry)
      entry -> path_change(entry)
    end)
  end

  defp path_change(%{"kind" => kind, "name" => path} = entry) do
    case File.lstat(path) do
      {:ok, stat} ->
        if identity(stat, content(kind, path)) == Map.take(entry, identity_keys()),
          do: [],
          else: [{path, "it was changed or replaced"}]

      {:error, reason} ->
        [{path, "#{:file.format_error(reason)}"}]
    end
  end

  defp account_change(%{"name" => name} = entry) do
    user = line("/etc/passwd", name)
    group = line("/etc/group", name)

    cond do
      user == nil or not account?(entry, user) -> [{"account #{name}", "it was changed"}]
      not group?(entry, group) -> [{"group #{name}", "it was changed"}]
      member?(name) -> [{"account #{name}", "it was added to a group"}]
      true -> []
    end
  end

  # The unit may run although setup never started it, for example after a restart of
  # the computer. Without its service gone, nothing it uses may be removed.
  defp stop(record) do
    unit = Install.unit()

    if Enum.any?(record["entries"], &(unit?(&1) and named?(&1))) do
      Machine.cmd("systemctl", ["stop", unit])

      case Machine.cmd("systemctl", ["show", "--property=ActiveState", "--value", unit]) do
        {state, 0} when state in ["inactive\n", "failed\n"] ->
          Machine.cmd("systemctl", ["reset-failed", unit])
          :ok

        {out, _} ->
          {:error, "The service could not be stopped: #{String.trim(out)}"}
      end
    else
      :ok
    end
  end

  defp unit?(entry),
    do: entry["kind"] == "file" and Path.basename(entry["name"]) == Install.unit()

  # Whether setup gave something its real name. If the temporary name is still there and
  # the real one leads elsewhere, somebody else took it first.
  defp named?(%{"inode" => inode, "name" => path, "temporary" => temporary}) do
    match?({:ok, %{inode: ^inode}}, File.lstat(path)) or
      File.lstat(temporary) == {:error, :enoent}
  end

  defp named?(_), do: false

  # Once the account is gone, only this tells whose group it was.
  defp know_group(record) do
    entry = Enum.find(record["entries"], &(&1["kind"] == "account"))
    user = entry && line("/etc/passwd", entry["name"])

    if user && account?(entry, user) do
      gid = user |> Enum.at(3) |> String.to_integer()
      record |> Record.put(Map.put(entry, "gid", gid))
    else
      record
    end
  end

  # A full disk must not keep anything from being removed. The older record on the disk
  # lists more, and what is gone already is no problem for another undo.
  defp save(record) do
    Record.save!(record)
  rescue
    _ -> record
  end

  # What is undone leaves the record at once. Whatever has its name later is not ours.
  defp undo(record, at) do
    {_, left} =
      record["entries"]
      |> Enum.reverse()
      |> Enum.reduce({record, []}, fn entry, {record, left} ->
        at.(entry["name"], :undo)
        found = for {:left, why} <- List.wrap(remove(entry, left)), do: why

        record = if found == [], do: save(Record.delete(record, entry["name"])), else: record

        at.(entry["name"], :undone)
        {record, left ++ found}
      end)

    if left == [] do
      with :ok <- discard(Record.draft()), :ok <- discard(Install.record()), do: :undone
    else
      {:left, left}
    end
  end

  # The record or its draft.
  defp discard(path) do
    case absent_or_removed(path, "file") do
      :ok -> :ok
      {:error, why} -> {:error, "#{path}: #{why}"}
    end
  end

  defp remove(%{"kind" => "service"}, _) do
    case File.lstat(Install.runtime()) do
      {:error, :enoent} -> :ok
      _ -> left(Install.runtime(), "systemd did not remove it with the service")
    end
  end

  defp remove(%{"kind" => "account"} = entry, left) do
    name = entry["name"]
    user = line("/etc/passwd", name)
    group = line("/etc/group", name)

    cond do
      user == nil ->
        Machine.sync!("/etc")
        group(entry, group)

      not account?(entry, user) ->
        # Without an ID in the record, setup never got to create one.
        if entry["uid"] || Enum.at(user, 4) == entry["comment"],
          do: left("account #{name}", "it was changed"),
          else: :ok

      member?(name) ->
        left("account #{name}", "it was added to a group")

      List.keymember?(left, Install.state(), 0) ->
        # Linux could give the ID, and with it the directory, to another account.
        left("account #{name}", "#{Install.state()} still belongs to it")

      true ->
        case Machine.cmd("userdel", [name]) do
          {_, 0} -> Machine.sync!("/etc") && group(entry, line("/etc/group", name))
          {out, _} -> left("account #{name}", String.trim(out))
        end
    end
  end

  defp remove(%{"kind" => kind, "name" => path, "temporary" => temporary} = entry, _) do
    named? = named?(entry)

    [
      # Nothing else can have this name.
      with({:error, why} <- absent_or_removed(temporary, kind), do: left(temporary, why)),
      if(named?, do: remove_named(entry, path, kind)),
      if(named? and unit?(entry), do: reload())
    ]
  end

  defp remove_named(entry, path, kind) do
    case File.lstat(path) == {:error, :enoent} || path_change(entry) do
      true -> gone(path)
      [] -> removed(path, kind)
      [{_, why}] -> left(path, why)
    end
  end

  defp reload do
    with {out, code} when code != 0 <- Machine.cmd("systemctl", ["daemon-reload"]),
         do: left(Install.unit(), "systemd did not read its units again: #{String.trim(out)}")
  end

  defp group(_, nil), do: :ok

  defp group(%{"gid" => _, "name" => name} = entry, group) do
    if group?(entry, group) do
      case Machine.cmd("groupdel", [name]) do
        {_, 0} -> Machine.sync!("/etc")
        {out, _} -> left("group #{name}", String.trim(out))
      end
    else
      left("group #{name}", "it was changed")
    end
  end

  defp group(_, _), do: :ok

  defp group?(entry, [_, _, gid, ""]), do: "#{entry["gid"]}" == gid
  defp group?(_, _), do: false

  defp account?(entry, [_, _, uid, gid, comment, home, shell]) do
    comment == entry["comment"] and home == entry["home"] and shell == entry["shell"] and
      (entry["uid"] in [nil, String.to_integer(uid)] and
         entry["gid"] in [nil, String.to_integer(gid)])
  end

  defp account?(_, _), do: false

  defp member?(name) do
    Enum.any?(lines("/etc/group"), fn line ->
      name in (line |> List.last() |> String.split(","))
    end)
  end

  defp line(file, name), do: Enum.find(lines(file), &(hd(&1) == name))

  defp lines(file),
    do: file |> File.read!() |> String.split("\n", trim: true) |> Enum.map(&String.split(&1, ":"))

  @doc "What tells a resource from anything else that could have its name."
  def identity(stat, content) do
    %{
      "inode" => stat.inode,
      "type" => to_string(stat.type),
      "uid" => stat.uid,
      "gid" => stat.gid,
      "mode" => Machine.mode(stat),
      "sha256" => content && Base.encode16(:crypto.hash(:sha256, content), case: :lower)
    }
  end

  defp identity_keys, do: ~w(inode type uid gid mode sha256)

  defp content("directory", _), do: nil

  defp content("link", path),
    do: with({:ok, to} <- File.read_link(path), do: to, else: (_ -> nil))

  # Only a regular file is read, so that nothing here can wait for one.
  defp content("file", path) do
    with {:ok, %{type: :regular}} <- File.lstat(path),
         {:ok, text} <- File.read(path),
         do: text,
         else: (_ -> nil)
  end

  defp removed(path, kind) do
    with {:error, why} <- absent_or_removed(path, kind), do: left(path, why)
  end

  # Looks first, since a read-only disk refuses to remove even what is not there.
  defp absent_or_removed(path, kind) do
    with {:ok, _} <- File.lstat(path), :ok <- Machine.remove(path, kind) do
      :ok
    else
      {:error, :enoent} -> gone(path)
      {:error, :eexist} -> {:error, "something else is in it"}
      {:error, reason} -> {:error, "#{:file.format_error(reason)}"}
    end
  end

  # An undo that was killed may have removed it, but not have waited for the disk.
  defp gone(path) do
    directory = Path.dirname(path)
    if File.dir?(directory), do: Machine.sync!(directory), else: :ok
  end

  defp left(name, why), do: {:left, {name, why}}
end

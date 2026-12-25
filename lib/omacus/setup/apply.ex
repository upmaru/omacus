defmodule Omacus.Setup.Apply do
  @moduledoc """
  Makes what an approved plan lists, one resource at a time, and undoes all of it if
  a step fails. The rules are in `docs/setup-apply.md`.
  """
  alias Omacus.{Install, Local}
  alias Omacus.Owner.Client
  alias Omacus.Setup.{Machine, Plan, Record, Undo}

  @doc """
  Returns `:ok`, or `{:error, reason, undone}` with what `Undo.run/1` returned.

  Tests pass `:at`, which is told about every point between two changes and can fail
  or end the program there. It cannot skip anything.
  """
  def run(plan, opts \\ []), do: run(plan, Record.new(plan.id, opts[:run]), opts)

  defp run(plan, record, opts) do
    # Before the first change, so a plan that cannot be followed changes nothing.
    steps = steps(plan)
    at = Keyword.get(opts, :at, fn _, _ -> :ok end)
    at.(Install.record(), :before)
    unchanged!(plan, nil, opts)
    Record.create!(record, &at.(Install.record(), &1))
    at.(Install.record(), :done)

    record =
      Enum.reduce(steps, record, fn resource, record ->
        unchanged!(plan, record, opts)
        record = step(resource, record, &at.(resource.name, &1))
        at.(resource.name, :done)
        record
      end)

    unchanged!(plan, record, opts)
    Record.save!(%{record | "state" => "complete"})
    :ok
  rescue
    # There may be a record that this run did not make.
    error -> {:error, Exception.message(error), Undo.run([run: record["run"]] ++ opts)}
  end

  # The group comes with the account, and the package manager owns the package.
  # systemd makes the last directory when it starts the service.
  defp steps(plan) do
    for %{action: "create"} = resource <- plan.resources,
        resource.kind != "group" and resource.name != Install.record() do
      case resource do
        %{kind: "package"} ->
          raise "the omacus package is not installed, and setup cannot install it"

        %{kind: "directory", name: name} ->
          if name == Install.runtime(),
            do: %{kind: "service", name: Install.unit()},
            else: resource

        %{kind: "file", content: content} when is_binary(content) ->
          resource

        %{kind: kind} when kind in ["account", "link"] ->
          resource
      end
    end
  end

  # What this run made must be as it made it, and everything else as the owner approved it.
  defp unchanged!(plan, record, opts) do
    ours = for {name, why} <- Undo.changes(record), do: "#{name}: #{why}"

    case ours ++ Plan.changes_besides(plan, made(record), opts) do
      [] -> :ok
      changes -> raise "something changed meanwhile: " <> Enum.join(changes, ", ")
    end
  end

  defp made(nil), do: []

  # The package has the name of the account, so a name alone is not enough.
  defp made(record) do
    made =
      Enum.flat_map(record["entries"], fn
        %{"kind" => "account", "name" => name} -> [{"account", name}, {"group", name}]
        %{"kind" => "service"} -> [{"directory", Install.runtime()}]
        %{"kind" => kind, "name" => name} -> [{kind, name}]
      end)

    [{"file", Install.record()} | made]
  end

  defp step(%{kind: "account", name: name} = account, record, at) do
    comment = "Omacus setup #{record["run"]}"

    entry = %{
      "kind" => "account",
      "name" => name,
      "comment" => comment,
      "home" => account.home,
      "shell" => account.shell
    }

    record = record |> Record.put(entry) |> Record.save!()
    at.(:recorded)

    Machine.cmd!(
      "useradd",
      ~w(--system --user-group --no-create-home --home-dir #{account.home}) ++
        ["--shell", account.shell, "--comment", comment, name]
    )

    at.(:made)
    {:ok, uid} = Local.account(name)
    {:ok, gid} = Local.account(name, "/etc/group")
    record |> Record.put(Map.merge(entry, %{"uid" => uid, "gid" => gid})) |> Record.save!()
  end

  defp step(%{kind: "service", name: unit}, record, at) do
    record = record |> Record.put(%{"kind" => "service", "name" => unit}) |> Record.save!()
    at.(:recorded)
    Machine.cmd!("systemctl", ["daemon-reload"])
    at.(:made)
    Machine.cmd!("systemctl", ["start", unit])
    at.(:named)
    answers!(40)
    record
  end

  defp step(%{kind: kind, name: path} = resource, record, at) do
    number = length(record["entries"])
    temporary = Path.join(Path.dirname(path), ".omacus-#{record["run"]}-#{number}")
    entry = %{"kind" => kind, "name" => path, "temporary" => temporary}
    record = record |> Record.put(entry) |> Record.save!()
    at.(:recorded)

    content = resource[:content] || resource[:to]
    stat = Machine.make!(temporary, kind, access(resource, record), content)
    at.(:made)

    record =
      record |> Record.put(Map.merge(entry, Undo.identity(stat, content))) |> Record.save!()

    at.(:identified)
    Machine.name!(temporary, path, kind, stat)
    at.(:named)
    if kind != "directory", do: :ok = Machine.remove(temporary, kind)
    record
  end

  defp access(%{kind: "link"}, _), do: nil

  defp access(%{owner: owner, group: owner, mode: mode}, record) do
    {uid, gid} =
      if owner == "root" do
        {0, 0}
      else
        %{"uid" => uid, "gid" => gid} = Record.entry(record, owner)
        {uid, gid}
      end

    {uid, gid, String.to_integer(mode, 8)}
  end

  # The service refuses root, but only after root has verified that it is the service.
  defp answers!(tries) do
    case Client.status(timeout: 2_000) do
      {:error, :refused} -> :ok
      _ when tries > 0 -> Process.sleep(250) && answers!(tries - 1)
      _ -> raise "the service started, but does not answer"
    end
  end
end

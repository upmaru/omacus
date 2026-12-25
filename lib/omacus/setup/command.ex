defmodule Omacus.Setup.Command do
  @moduledoc """
  The `omacus setup` commands. Only `apply` and `undo` change anything.
  """
  alias Omacus.Local
  alias Omacus.Setup.{Apply, Check, Host, Incus, Machine, Plan, Undo}

  # A plan is a few kilobytes.
  @max_file 1_000_000

  @results %{
    suitable: {0, "Omacus can be set up on this computer."},
    unsuitable: {10, "Omacus cannot be set up on this computer yet."},
    unknown: {11, "Could not tell whether Omacus can be set up on this computer."}
  }

  @incus_question """
  Setup can ask Incus for the names of all its projects, so that the plan also shows the ones
  without instances. Setup needs no answer to this, and changes no project either way.

  If Incus is stopped, asking starts it. Incus can then also start its networks and instances.

  To let setup ask Incus once, type: ask incus
  Anything else is a no:\s\
  """

  @doc "Returns the exit code and what to print, or `:usage`."
  def run(["check" | args], opts) do
    case OptionParser.parse(args, strict: [json: :boolean, router: :string]) do
      {given, [], []} -> with_router(given, &check(&1, given[:json], opts))
      _ -> :usage
    end
  end

  def run(["plan" | args], opts) do
    options =
      [json: :boolean, router: :string, target: :string, domain: :string, owner: :string]

    case OptionParser.parse(args, strict: options) do
      {given, [], []} -> with_router(given, &plan(&1, given, opts))
      _ -> :usage
    end
  end

  def run(["review", path], opts) when binary_part(path, 0, 1) != "-", do: review(path, opts)
  def run(["apply", path], opts) when binary_part(path, 0, 1) != "-", do: apply_plan(path, opts)
  def run(["undo"], opts), do: undo(opts)
  def run(_, _), do: :usage

  defp with_router(given, fun) do
    router = Keyword.get(given, :router, Host.router())

    if String.starts_with?(router, "/"),
      do: fun.(router),
      else: {2, "", "--router needs an absolute path.\n"}
  end

  defp check(router, json?, opts) do
    findings = opts |> Keyword.put(:router, router) |> Host.facts() |> Check.findings()
    report(Check.result(findings), findings, [], json?)
  end

  defp plan(router, given, opts) do
    with {:ok, owner} <- owner(given[:owner], opts),
         :ok <- Plan.valid(given[:target], given[:domain], owner, router) do
      input = %{target: given[:target], domain: given[:domain], owner: owner, router: router}

      case Plan.make(input, opts) do
        {:ok, plan} ->
          {code, _} = @results[plan.result]
          {code, if(given[:json], do: JSON.encode!(plan) <> "\n", else: show(plan)), ""}

        {:error, result, findings, problems} ->
          report(result, findings, problems, given[:json])
      end
    else
      {:error, text} -> {2, "", text <> "\n"}
    end
  end

  # Root acts for someone else, and must say for whom.
  defp owner(nil, opts) do
    uid = Keyword.get_lazy(opts, :own_uid, &Local.own_uid/0)

    case uid != 0 && Plan.account_name(uid, opts) do
      name when is_binary(name) -> {:ok, name}
      _ -> {:error, "--owner needs the name of the account that will own this installation."}
    end
  end

  defp owner(name, _), do: {:ok, name}

  defp review(path, opts) do
    with {:ok, plan} <- agreed(path, "approve", opts) do
      {0,
       "\nYou approved plan #{Plan.short(plan)}, and it still holds.\n" <>
         "Nothing was changed, and your approval is not kept. To make these changes, use " <>
         "omacus setup apply.\n", ""}
    end
  end

  # The approval counts for this run only.
  defp apply_plan(path, opts) do
    with :ok <- may_change(),
         {:ok, plan} <- agreed(path, "apply", opts) do
      IO.write("\nApplying. If this is interrupted, run: omacus setup undo\n")

      case Apply.run(plan, opts) do
        :ok ->
          {0,
           "Omacus is set up, and its service runs. To see its status, use omacus status as " <>
             "#{plan.owner.name}.\nExOS does not trust it yet. omacus key shows what whoever runs " <>
             "ExOS needs for that.\n", ""}

        {:error, reason, undone} ->
          {code, out, err} = undone(undone)
          code = if code == 0, do: 15, else: code
          {code, "", "Setup failed: #{Check.printable(reason)}\n" <> out <> err}
      end
    end
  end

  defp undo(opts) do
    with :ok <- may_change(), do: opts |> Undo.run() |> undone()
  end

  defp may_change do
    with :ok <- Machine.allowed(),
         :ok <- Machine.lock() do
      # Ended by any signal, a run is undone from its record. Erlang would otherwise
      # stop in its own time.
      for signal <- [:sigterm, :sighup], do: :os.set_signal(signal, :default)
      :ok
    else
      {:error, text} -> {17, "", text <> " Nothing was changed.\n"}
    end
  end

  defp undone(:undone), do: {0, "Everything that setup created is gone again.\n", ""}
  defp undone(:nothing), do: {0, "There is nothing to undo.\n", ""}

  defp undone({:not_ours, path}) do
    {0,
     "#{path} is from another setup, so it was left and nothing was undone. If that setup " <>
       "was interrupted, omacus setup undo removes what it created.\n", ""}
  end

  defp undone(:complete),
    do: {17, "", "Setup finished, so it cannot be undone this way. Nothing was changed.\n"}

  defp undone({:left, left}) do
    {16, "",
     "Not everything could be undone. These are left:\n" <>
       Enum.map_join(left, fn {name, why} -> "  #{Check.printable("#{name}: #{why}")}\n" end) <>
       "Look at them, and then run omacus setup undo again.\n"}
  end

  defp undone({:error, text}) do
    {16, "",
     "Undoing stopped. #{Check.printable(text)}\nOnce that is solved, run omacus setup undo again.\n"}
  end

  # The plan as it is now, if the owner typed exactly the right words.
  defp agreed(path, word, opts) do
    with {:ok, old} <- load(path),
         {:ok, plan} <- Plan.again(old, opts),
         {:known, _, true} <- {:known, plan, plan.result == :suitable} do
      case word == "apply" && answer(@incus_question, opts) do
        "ask incus\n" -> ask_incus(path, old, opts)
        :no_terminal -> refused({:answer, false}, path)
        _ -> confirmed(path, old, plan, word, opts)
      end
    else
      refused -> refused(refused, path)
    end
  end

  # Only after a yes, since this can start Incus. The computer may then be another one.
  defp ask_incus(path, old, opts) do
    IO.write("\nAsking Incus. If it has to start, this can take a minute.\n\n")
    projects = Incus.projects(Incus.socket(), 0)

    result =
      case Plan.again(old, opts) do
        {:ok, plan} -> confirmed(path, old, Plan.with_projects(plan, projects), "apply", opts)
        refused -> refused(refused, path)
      end

    with {code, out, err} <- result,
         do: {code, out, err <> "Incus was asked for its projects, which can have started it.\n"}
  end

  defp confirmed(path, old, plan, word, opts) do
    phrase = "#{word} #{Plan.short(plan)}"

    # Something may have changed while the owner was reading.
    with {:answer, true} <-
           {:answer, answer(show(plan) <> prompt(word, phrase), opts) == phrase <> "\n"},
         {:ok, _} <- Plan.again(old, opts) do
      {:ok, plan}
    else
      refused -> refused(refused, path)
    end
  end

  defp answer(text, opts), do: Keyword.get(opts, :ask, &ask/1).(text)

  defp refused({:known, plan, _}, _) do
    {11, show(plan),
     "This plan cannot be approved, because not everything is known. Root can see more. " <>
       "Nothing was changed.\n"}
  end

  defp refused({:answer, _}, _), do: {13, "", "\nNot approved. Nothing was changed.\n"}

  defp refused({:stale, changes}, _) do
    {12, "",
     "This plan no longer holds. Nothing was changed.\n" <>
       Enum.map_join(changes, &"  #{Check.printable(&1)}\n") <> "Make a new plan.\n"}
  end

  defp refused(_, path),
    do: {14, "", "#{Check.printable(path)} is not a plan saved with omacus setup plan --json.\n"}

  defp load(path) do
    with {:ok, %{type: :regular, size: size}} when size <= @max_file <- File.stat(path),
         {:ok, text} <- File.read(path),
         {:ok, %{} = plan} <- JSON.decode(text),
         do: {:ok, plan},
         else: (_ -> :error)
  end

  defp prompt("approve", phrase),
    do: "\nTo approve exactly this plan, type: #{phrase}\nAnything else is a no: "

  defp prompt("apply", phrase) do
    "\nIf a step fails, setup undoes the steps before it.\n" <>
      "To make exactly these changes now, type: #{phrase}\nAnything else is a no: "
  end

  # Without a terminal at both ends nobody has read the plan. An answer cut off by
  # the end of input has no line break, so it does not count either.
  defp ask(text) do
    terminal = :io.getopts()

    if is_list(terminal) && terminal[:stdin] && terminal[:stdout] do
      IO.write(text)
      IO.gets("")
    else
      IO.write(:stderr, "A plan can only be approved in a terminal.\n")
      :no_terminal
    end
  end

  defp report(result, findings, problems, json?) do
    {code, text} = Map.fetch!(@results, result)
    problems = for {_, problem} <- problems, do: Check.printable(problem)

    if json? do
      extra = if problems == [], do: %{}, else: %{problems: problems}
      {code, JSON.encode!(Map.merge(%{result: result, findings: findings}, extra)) <> "\n", ""}
    else
      problems = if problems == [], do: "", else: "\nNo plan can be made:\n" <> list(problems)
      {code, Enum.map_join(findings, &finding/1) <> problems <> "\n" <> text <> "\n", ""}
    end
  end

  defp finding(%{check: check, result: result, found: found, why: why}) do
    name = check |> to_string() |> String.replace("_", " ")
    "#{String.pad_trailing(to_string(result), 9)}#{name}: #{found}\n         #{why}\n"
  end

  defp show(plan) do
    {known, unknown} = Enum.split_with(plan.findings, &(&1.result == :ok))
    by = Enum.group_by(plan.resources, & &1.action)

    {incus, every_service} =
      by["watch"] |> Enum.reject(&(&1.now == "absent")) |> Enum.split_with(&(&1.kind == "socket"))

    """
    Setup plan #{Plan.short(plan)}. Nothing has been changed.

    Target  #{plan.target}
    Domain  #{plan.domain}
    Owner   #{plan.owner.name}, account #{plan.owner.uid}
    Router  #{plan.router.socket}, account #{plan.router.uid}
    Build   Omacus #{plan.build.version} for #{plan.build.machine}
    Incus   #{incus(plan.incus)}
    """ <>
      if(unknown == [],
        do: "",
        else:
          "\nNOT KNOWN, so this plan cannot be approved:\n" <> Enum.map_join(unknown, &finding/1)
      ) <>
      "\nOmacus would create and own:\n" <>
      Enum.map_join(by["create"], &resource/1) <>
      "\nExists already and stays as it is:\n" <>
      Enum.map_join(by["keep"], &"  #{&1.kind} #{&1.name} (#{&1.now})\n") <>
      "\nMust stay absent, because systemd would use it to change the unit:\n" <>
      absent(by["absent"]) <>
      "\nMust stay closed to the service, because it leads to Incus:\n" <>
      Enum.map_join(incus, &"  #{&1.kind} #{&1.name} (#{&1.now})\n") <>
      if(every_service == [],
        do: "",
        else:
          "\nChanges every service, so also this one. Look at what is in it:\n" <>
            Enum.map_join(every_service, &"  #{&1.kind} #{&1.name} (#{&1.now})\n")
      ) <>
      "\nTrust:\n" <>
      list(plan.trust) <>
      "\nWhat this plan cannot tell:\n" <>
      list(plan.limits) <>
      "\nThe setup check found:\n" <>
      Enum.map_join(known, &"  #{String.replace(to_string(&1.check), "_", " ")}: #{&1.found}\n")
  end

  defp incus(%{asked: false}), do: "not asked for its projects"
  defp incus(%{projects: names}), do: "has these projects: #{Enum.join(names, ", ")}"
  defp incus(%{problem: why}), do: "asked for its projects, but #{why}"

  # The same few names in many directories, so each is written once.
  defp absent(resources) do
    resources
    |> Enum.chunk_by(&Path.dirname(&1.name))
    |> Enum.group_by(fn chunk -> Enum.map(chunk, &Path.basename(&1.name)) end, fn [first | _] ->
      Path.dirname(first.name)
    end)
    |> Enum.map_join(fn {names, dirs} ->
      "  #{Enum.join(names, ", ")}\n" <> Enum.map_join(dirs, &"    in #{&1}\n")
    end)
  end

  defp resource(resource) do
    detail =
      case resource do
        %{to: to} -> " -> #{to}"
        %{owner: owner, group: group, mode: mode} -> ", #{owner}:#{group}, mode #{mode}"
        %{shell: shell} -> ", group #{resource.group}, home #{resource.home}, shell #{shell}"
        %{path: path} -> " #{resource.version} in #{path}"
        _ -> ""
      end

    content =
      for line <- lines(resource[:content]),
          do: "      | #{line}\n"

    "  #{resource.kind} #{resource.name}#{detail}\n    #{resource.why}\n#{content}"
  end

  defp lines(nil), do: []
  defp lines(text), do: text |> String.trim_trailing("\n") |> String.split("\n")

  defp list(texts), do: Enum.map_join(texts, &"  - #{&1}\n")
end

defmodule Omacus.Setup.Plan do
  @moduledoc """
  The exact changes setup would make, for the owner to review. Nothing here
  changes anything.

  A plan records what it found at every path and account it depends on. The
  same questions asked again show whether it still holds. The rules are in
  `docs/setup-plan.md`.
  """
  import Bitwise
  alias Omacus.{Config, Install, Local}
  alias Omacus.Owner.Protocol
  alias Omacus.Setup.{Check, Host, Incus, Record}

  @version 1
  @units "/etc/systemd/system"
  @wants @units <> "/multi-user.target.wants"
  # The whole system search path of systemd.unit(5), first match first.
  @search ~w(/etc/systemd/system.control /run/systemd/system.control /run/systemd/transient) ++
            ~w(/run/systemd/generator.early /etc/systemd/system /etc/systemd/system.attached) ++
            ~w(/run/systemd/system /run/systemd/system.attached /run/systemd/generator) ++
            ~w(/usr/local/lib/systemd/system /usr/lib/systemd/system /run/systemd/generator.late)
  # A unit in one directory replaces the same unit in a later one. The others count
  # from every directory: settings, and links to units that start with this one.
  @unit_names ["", ".d", ".wants", ".requires", ".upholds"]
  # Members of these can take over the computer or reach Incus directly.
  @powerful ~w(root wheel incus incus-admin docker lxd disk)

  @record Install.record()
  @undo "If a setup was interrupted, omacus setup undo removes what it created."
  # Incus listens here for its administrators, and for other users if that is set up.
  @incus Incus.socket()
  @incus_users "/var/lib/incus/unix.socket.user"

  @unasked "Incus projects without instances do not show. Finding them means asking Incus, which " <>
             "can start it, so omacus setup apply asks you about that separately."

  @doc """
  Look at the computer and make a plan for `target`, `domain`, `owner` and `router`.

  Returns `{:ok, plan}`, or `{:error, result, findings, problems}` when setup
  could not work or too little is known to say what it would do.
  """
  def make(input, opts \\ []) do
    look = look(input, opts)
    findings = Check.findings(look.facts)
    result = Check.result(findings)
    problems = problems(look)

    cond do
      result == :unsuitable -> {:error, :unsuitable, findings, problems}
      Enum.any?(problems, &match?({:blocks, _}, &1)) -> {:error, :unsuitable, findings, problems}
      problems != [] -> {:error, :unknown, findings, problems}
      true -> {:ok, plan(look, result, findings)}
    end
  end

  @doc """
  Look again. Returns `{:ok, plan}` if everything the plan depends on is as it
  was, and `{:stale, changes}` if not. `old` is a decoded plan and not trusted:
  only its target, domain, owner and router are used, and the rest is compared.
  """
  def again(old, opts \\ []) do
    with {:ok, input} <- input(old) do
      look = look(input, opts)

      case changes(old, look) do
        [] ->
          case make(input, opts) do
            {:ok, new} -> if same?(old, new), do: {:ok, new}, else: edited()
            {:error, _, _, []} -> edited()
            {:error, _, _, problems} -> {:stale, for({_, problem} <- problems, do: problem)}
          end

        changes ->
          {:stale, changes}
      end
    end
  end

  @doc "What is not as the plan says, apart from the resources in `made`, as `{kind, name}`."
  def changes_besides(plan, made, opts) do
    old = plan |> JSON.encode!() |> JSON.decode!()
    {:ok, input} = input(old)
    changes(old, look(input, opts), made)
  end

  defp edited, do: {:stale, ["the plan was edited, or made by another version of Omacus"]}

  # What was found may be worded differently, for example with another bridge.
  defp same?(old, new), do: bound(old) == new |> JSON.encode!() |> JSON.decode!() |> bound()

  defp bound(plan) do
    findings = for finding <- plan["findings"], do: Map.take(finding, ["check", "result"])
    Map.put(plan, "findings", findings)
  end

  defp input(
         %{"version" => @version, "id" => id, "findings" => findings, "resources" => resources} =
           plan
       )
       when is_binary(id) and is_list(findings) and is_list(resources) do
    with %{"target" => target, "domain" => domain} <- plan,
         %{"owner" => %{"name" => owner}, "router" => %{"socket" => router}} <- plan,
         :ok <- valid(target, domain, owner, router),
         true <- Enum.all?(findings, &match?(%{"check" => _, "result" => _}, &1)),
         true <- Enum.all?(resources, &match?(%{"kind" => _, "name" => _, "now" => _}, &1)) do
      {:ok, %{target: target, domain: domain, owner: owner, router: router}}
    else
      _ -> :error
    end
  end

  defp input(_), do: :error

  @doc "Whether these can be planned for at all, before anything is looked at."
  def valid(target, domain, owner, router) do
    cond do
      not Protocol.target?(target) ->
        {:error, "The target is not an ExOS host ID."}

      not Config.domain?(domain) ->
        {:error, "--domain needs the routing domain in the seed of ExOS, in lower case."}

      not (plain?(owner) and not String.contains?(owner, [":", " "])) ->
        {:error, "The owner is not an account name."}

      not (plain?(router) and String.starts_with?(router, "/")) ->
        {:error, "The router needs an absolute path."}

      true ->
        :ok
    end
  end

  # No line breaks or anything else that could disguise what the owner reads.
  defp plain?(text),
    do:
      is_binary(text) and text != "" and String.printable?(text) and not (text =~ ~r/[[:cntrl:]]/)

  @doc "The name of a local account, or nil."
  def account_name(uid, opts) do
    with accounts when is_map(accounts) <- entries(elem(observe(Host.router(), opts), 0).accounts),
         {name, _} <- Enum.find(accounts, fn {_, {id, _}} -> id == uid end),
         do: name,
         else: (_ -> nil)
  end

  # Everything a plan is made from.
  defp look(input, opts) do
    {facts, states} = observe(input.router, opts)
    accounts = entries(facts.accounts)
    groups = entries(facts.groups)

    %{
      input: input,
      facts: facts,
      owner: if(is_map(accounts), do: accounts[input.owner]),
      accounts: accounts,
      groups: groups,
      states: states,
      access: access(facts, groups)
    }
  end

  # Tests invent a computer with `:observe`.
  defp observe(router, opts) do
    case opts[:observe] do
      nil -> {Host.facts(router: router), Host.details(paths())}
      fun -> fun.(router, paths())
    end
  end

  # Paths that setup would create, those above them, all that systemd reads, and
  # what the service must not reach.
  defp paths do
    own = [
      Install.record(),
      Install.program(),
      Install.config(),
      Install.runtime(),
      Install.state(),
      unit(),
      link()
    ]

    Enum.uniq(
      Enum.flat_map(own, &Host.parents/1) ++
        own ++ other_units() ++ every_service() ++ [@incus, @incus_users, Record.draft()]
    )
  end

  defp unit, do: Path.join(@units, Install.unit())
  defp link, do: Path.join(@wants, Install.unit())

  defp other_units do
    for dir <- @search,
        name <- @unit_names,
        path = Path.join(dir, Install.unit() <> name),
        path != unit(),
        do: path
  end

  # Settings for all services. A distribution may ship some.
  defp every_service, do: for(dir <- @search, do: Path.join(dir, "service.d"))

  defp entries({:ok, text}) do
    for line <- text |> String.split("\n") |> Enum.reverse(),
        [name, _, id | rest] <- [String.split(line, ":")],
        {id, ""} <- [Integer.parse(id)],
        into: %{},
        do: {name, {id, rest}}
  end

  defp entries(error), do: error

  # Which group, if any, the service needs to connect to the router.
  defp access(%{router_socket: {:ok, socket}, router_parents: parents}, groups)
       when is_map(groups) do
    steps = [{0o002, 0o020, socket} | for({_, {:ok, stat}} <- parents, do: {0o001, 0o010, stat})]
    names = for {name, {id, _}} <- groups, id == socket.gid, do: name

    cond do
      Enum.all?(steps, fn {other, _, stat} -> (stat.mode &&& other) != 0 end) ->
        :open

      not Enum.all?(steps, fn {other, group, stat} ->
        (stat.mode &&& if(stat.gid == socket.gid, do: group, else: other)) != 0
      end) ->
        {:blocks, "the service account could not connect to the router"}

      names == [] or socket.gid not in 1..999 or Enum.any?(names, &(&1 in @powerful)) or
          not Enum.all?(names, &(&1 =~ ~r/\A[a-z_][a-z0-9_-]{0,30}\z/)) ->
        {:blocks,
         "connecting to the router needs group #{socket.gid}, which Omacus must not join"}

      true ->
        {:group, names |> Enum.sort() |> hd(), socket.gid}
    end
  end

  # The check already says that there is no router.
  defp access(%{router_socket: {:error, :enoent}}, _), do: :no_router
  defp access(_, _), do: {:unknown, "could not read who may connect to the router"}

  # Why there can be no plan, apart from what the check found.
  defp problems(look) do
    interrupted(look) ++
      owner(look) ++
      Enum.filter([look.access], &match?({_, _}, &1)) ++
      incus(look) ++ names_taken(look) ++ Enum.flat_map(resources(look), &problem(&1, look))
  end

  # Setup never leaves this behind, unless it was interrupted before it had a record.
  defp interrupted(look) do
    if look.states[Record.draft()] in [nil, {:error, :enoent}],
      do: [],
      else: [{:blocks, "#{Record.draft()} exists. #{@undo}"}]
  end

  # The service must not reach Incus, neither as any account nor with the router's group.
  defp incus(look) do
    group = with {:group, _, gid} <- look.access, do: gid, else: (_ -> nil)

    for path <- [@incus, @incus_users],
        problem = incus(path, look.states[path], group),
        do: problem
  end

  # A socket for other users is optional. `problem/2` reports other errors.
  defp incus(@incus, {:error, :enoent}, _),
    do: {:unknown, "could not find #{@incus}, so not who may connect to it"}

  defp incus(_, {:error, _}, _), do: nil

  defp incus(path, {:ok, stat}, group) do
    cond do
      not Local.socket_file?(stat) ->
        {:unknown, "#{path} is not a socket, so who may connect to Incus is not known"}

      (stat.mode &&& 0o002) != 0 ->
        {:blocks, "every account can connect to Incus on #{path}, so the service could too"}

      stat.gid == group and (stat.mode &&& 0o020) != 0 ->
        {:blocks,
         "connecting to the router needs group #{group}, which can connect to Incus on #{path}"}

      true ->
        nil
    end
  end

  defp owner(%{accounts: {:error, _}}), do: [{:unknown, "could not read the local accounts"}]
  defp owner(%{owner: nil, input: %{owner: name}}), do: [{:blocks, "there is no account #{name}"}]

  defp owner(%{owner: {uid, _}, input: %{owner: name}}) do
    if uid in 1000..65_533,
      do: [],
      else: [{:blocks, "#{name} is not a person's account, so it cannot be the owner"}]
  end

  defp names_taken(look) do
    for {kind, entries} <- [{"account", look.accounts}, {"group", look.groups}],
        is_map(entries) and is_map_key(entries, Install.account()),
        do:
          {:blocks,
           "the #{kind} #{Install.account()} exists already, and Omacus cannot tell who made it"}
  end

  defp problem(%{kind: kind}, _) when kind in ["account", "group"], do: []

  defp problem(%{kind: "package", path: path, action: "create"}, look) do
    case look.states[path] do
      {:error, :enoent} -> []
      _ -> [{:blocks, "#{path} exists, but the omacus package is not installed"}]
    end
  end

  defp problem(%{kind: "package", path: path}, look) do
    built = String.replace(Install.version(), "-", "_")

    cond do
      not match?({:ok, _}, look.states[path]) or
          not Local.safe_directory?(elem(look.states[path], 1), [0]) ->
        [{:blocks, unsafe(path)}]

      Enum.any?(installed(look), &String.starts_with?(&1, built <> "-")) ->
        []

      true ->
        [{:blocks, "the installed omacus package is not this version, #{Install.version()}"}]
    end
  end

  defp problem(%{action: action, name: path}, look) do
    case {action, look.states[path]} do
      # The check has judged the router's path.
      {_, nil} ->
        []

      {"keep", {:error, :enoent}} ->
        [{:blocks, "#{path} does not exist"}]

      {_, {:error, :enoent}} ->
        []

      {_, {:error, reason}} ->
        [{:unknown, "could not read #{path}: #{:file.format_error(reason)}"}]

      {"keep", {:ok, stat}} ->
        if Local.safe_directory?(stat, [0]), do: [], else: [{:blocks, unsafe(path)}]

      {"watch", {:ok, _}} ->
        []

      {_, {:ok, _}} when path == @record ->
        [{:blocks, "#{path} exists, so Omacus was set up already. #{@undo}"}]

      {_, {:ok, _}} ->
        [{:blocks, "#{path} exists already, and Omacus cannot tell who made it"}]
    end
  end

  defp unsafe(path), do: "#{path} is not a directory that only root can change"

  defp plan(look, result, findings) do
    {uid, _} = look.owner
    {:ok, %{uid: router}} = look.facts.router_socket

    plan = %{
      version: @version,
      result: result,
      target: look.input.target,
      domain: look.input.domain,
      owner: %{name: look.input.owner, uid: uid},
      router: %{socket: look.input.router, uid: router},
      build: %{version: Install.version(), machine: machine(look)},
      findings: findings,
      resources: resources(look),
      trust: trust(look, uid, router),
      incus: %{asked: false},
      limits: limits(look)
    }

    Map.put(plan, :id, id(plan))
  end

  @doc "The plan with what Incus said about its projects, which gives it another ID."
  def with_projects(plan, answer) do
    others = List.delete(plan.limits, @unasked)

    {incus, limits} =
      case answer do
        {:ok, names} ->
          {%{asked: true, projects: names}, others}

        {:error, why} ->
          {%{asked: true, problem: why},
           ["Incus projects without instances do not show, because asking Incus failed." | others]}
      end

    plan = plan |> Map.delete(:id) |> Map.merge(%{incus: incus, limits: limits})
    Map.put(plan, :id, id(plan))
  end

  @doc "Short enough to read and type. The plan itself has the whole ID."
  def short(%{id: id}), do: binary_part(id, 0, 16)

  # Different for any other plan.
  defp id(plan) do
    bound = plan |> JSON.encode!() |> JSON.decode!() |> bound()

    :crypto.hash(:sha256, :erlang.term_to_binary(bound, [:deterministic, minor_version: 2]))
    |> Base.encode16(case: :lower)
  end

  defp machine(%{facts: %{machine: {:ok, text}}}), do: String.trim(text)
  defp machine(_), do: "unknown"

  # Each says what is there now, which is what `again/2` compares.
  defp resources(look) do
    account = Install.account()
    root = %{owner: "root", group: "root"}
    service = %{owner: account, group: account}

    created = [
      %{
        kind: "package",
        name: "omacus",
        path: Install.program(),
        version: Install.version(),
        why: "The service and this command. The package manager installs and owns it."
      },
      Map.merge(root, %{
        kind: "file",
        name: Install.record(),
        mode: "0644",
        why: "Records what setup created, so that it can be undone."
      }),
      %{kind: "group", name: account, why: "A system group with no other members."},
      %{
        kind: "account",
        name: account,
        group: account,
        home: "/",
        shell: "/usr/bin/nologin",
        why:
          "A system account that nobody can log in to. Linux picks a free ID below 1000. Its " <>
            "comment names the setup that created it."
      },
      Map.merge(root, %{
        kind: "directory",
        name: Path.dirname(Install.config()),
        mode: "0755",
        why: "Holds the configuration."
      }),
      Map.merge(root, %{
        kind: "file",
        name: Install.config(),
        mode: "0644",
        content: config(look),
        why: "Names the owner, the target, its routing domain and the router."
      }),
      Map.merge(service, %{
        kind: "directory",
        name: Install.state(),
        mode: "0700",
        why: "Private to the service, for its key and receipts. Removing Omacus keeps it."
      }),
      Map.merge(root, %{
        kind: "file",
        name: unit(),
        mode: "0644",
        content: unit_file(look.access),
        why: "The systemd unit. Setup makes systemd read all units again and starts this one."
      }),
      Map.merge(root, %{
        kind: "link",
        name: link(),
        to: unit(),
        why: "Starts the service with the computer."
      }),
      Map.merge(service, %{
        kind: "directory",
        name: Install.runtime(),
        mode: "0755",
        why:
          "Holds the owner socket, and the public part of the installation key for every account " <>
            "to read. systemd makes it when the service starts and removes it after."
      })
    ]

    created =
      for resource <- created do
        there? = resource.kind == "package" and installed(look) != []
        Map.put(resource, :action, if(there?, do: "keep", else: "create"))
      end

    names = for resource <- created, do: resource.name

    absent =
      for path <- other_units(), path not in names do
        %{
          kind: "path",
          name: path,
          action: "absent",
          why: "systemd would use it to change or replace the unit."
        }
      end

    watched =
      for path <- every_service() do
        %{
          kind: "directory",
          name: path,
          action: "watch",
          why: "Its settings apply to every service, so also to this one."
        }
      end ++
        for path <- [@incus, @incus_users] do
          %{kind: "socket", name: path, action: "watch", why: "The service must not reach Incus."}
        end

    above =
      names
      |> Enum.filter(&String.starts_with?(&1, "/"))
      |> Enum.concat([Install.program()])
      |> Enum.flat_map(&Host.parents/1)
      |> Enum.uniq()
      |> Enum.reject(&(&1 in names))
      |> Enum.sort()

    kept =
      for(path <- above, do: %{kind: "directory", name: path, why: "Omacus is placed below it."}) ++
        for path <- Host.parents(look.input.router), path not in above do
          %{kind: "directory", name: path, why: "The router is below it."}
        end ++
        [
          %{kind: "socket", name: look.input.router, why: "The service connects to it."},
          %{kind: "account", name: look.input.owner, why: "The owner."}
        ] ++
        case look.access do
          {:group, name, _} -> [%{kind: "group", name: name, why: "May connect to the router."}]
          _ -> []
        end

    kept = for resource <- kept, do: Map.put(resource, :action, "keep")

    for resource <- created ++ absent ++ watched ++ kept,
        do: Map.put(resource, :now, now(resource, look))
  end

  # The same words for the same state, since these are compared.
  defp now(%{kind: "account", name: name}, look), do: entry(look.accounts, name)
  defp now(%{kind: "group", name: name}, look), do: entry(look.groups, name)

  defp now(%{kind: "package", path: path}, look) do
    case installed(look) do
      [] -> detail(look.states[path])
      versions -> "version #{Enum.join(versions, ", ")}, #{detail(look.states[path])}"
    end
  end

  defp now(%{name: path}, look) do
    routes = Map.new(look.facts.router_parents)
    detail(look.states[path] || routes[path] || look.facts.router_socket)
  end

  # Without a list of packages the check already says what is wrong.
  defp installed(%{facts: %{packages: {:ok, packages}}}), do: Host.versions(packages, "omacus")
  defp installed(_), do: []

  defp entry({:error, _} = error, _), do: detail(error)

  defp entry(entries, name) do
    case entries[name] do
      nil -> "absent"
      {id, _} -> "ID #{id}"
    end
  end

  defp detail({:error, :enoent}), do: "absent"
  defp detail({:error, reason}), do: "could not be read: #{:file.format_error(reason)}"

  defp detail({:ok, stat}) do
    mode = (stat.mode &&& 0o7777) |> Integer.to_string(8) |> String.pad_leading(4, "0")
    "#{type(stat)}, account #{stat.uid}, group #{stat.gid}, mode #{mode}"
  end

  defp type(%{type: :regular}), do: "file"
  defp type(%{type: :symlink}), do: "link"
  defp type(%{type: :directory}), do: "directory"
  defp type(stat), do: if(Local.socket_file?(stat), do: "socket", else: "special file")

  # The service's own rules decide whether this is usable.
  defp config(%{owner: {uid, _}, facts: %{router_socket: {:ok, %{uid: router}}}} = look) do
    doc = %{
      "version" => 1,
      "owner_uid" => uid,
      "target" => look.input.target,
      "domain" => look.input.domain,
      "router" => %{"socket" => look.input.router, "uid" => router}
    }

    with {:ok, _} <- Config.build(doc, nil), do: JSON.encode!(doc) <> "\n", else: (_ -> nil)
  end

  defp config(_), do: nil

  defp unit_file(access) do
    group = with {:group, name, _} <- access, do: "SupplementaryGroups=#{name}\n", else: (_ -> "")

    """
    [Unit]
    Description=Omacus service
    Documentation=https://github.com/upmaru/omacus

    [Service]
    Type=exec
    User=#{Install.account()}
    Group=#{Install.account()}
    #{group}WorkingDirectory=/
    ExecStart=#{Install.program()}/bin/omacusd start
    Restart=on-failure
    RestartSec=1
    RuntimeDirectory=#{Path.basename(Install.runtime())}
    RuntimeDirectoryMode=0755
    StateDirectory=#{Path.basename(Install.state())}
    StateDirectoryMode=0700
    LimitCORE=0
    NoNewPrivileges=yes
    ProtectSystem=strict
    ProtectHome=yes
    PrivateTmp=yes

    [Install]
    WantedBy=multi-user.target
    """
  end

  defp trust(look, uid, router) do
    [
      "#{look.input.owner} (account #{uid}) becomes the owner. Any program under that account, " <>
        "including an agent, can read the target and its health.",
      "Omacus trusts account #{router} to answer as the ExOS router on #{look.input.router}."
    ] ++
      case look.access do
        {:group, name, _} ->
          [
            "The service gets the rights of the group #{name}, to connect to the router. " <>
              "The group itself is not changed."
          ]

        _ ->
          []
      end ++
      [
        "The service makes an installation key once setup has finished. Only its account and " <>
          "root can read the private part. ExOS gets no new trust. Whoever runs ExOS adds the key there, " <>
          "and grants what it may do, in separate steps.",
        "The service gets no access to Incus."
      ]
  end

  defp limits(look) do
    if(installed(look) == [],
      do: [
        "The omacus package is not installed, and setup cannot install it. This plan is for review only."
      ],
      else: []
    ) ++
      [
        @unasked,
        "Whether the router serves #{look.input.target} is not known. Whoever runs ExOS can tell.",
        "Accounts, groups and access lists that are not in /etc/passwd, /etc/group or the file " <>
          "modes do not show.",
        "The plan records that a service.d directory exists, but not what is in it. Units under " <>
          "other names that refer to #{Install.unit()} do not show either."
      ] ++
      case look.access do
        {:group, name, _} ->
          ["Apart from Incus, what else the group #{name} can open is not known."]

        _ ->
          []
      end
  end

  defp changes(old, look, made \\ []) do
    before = Map.new(old["resources"], &{{&1["kind"], &1["name"]}, &1["now"]})

    resources =
      for resource <- resources(look),
          {resource.kind, resource.name} not in made,
          was = Map.get(before, {resource.kind, resource.name}, resource.now),
          was != resource.now,
          do:
            "#{resource.kind} #{resource.name} was #{inspect(was)} and is now #{inspect(resource.now)}"

    results = Map.new(old["findings"], &{&1["check"], &1["result"]})

    findings =
      for %{check: check, result: result} <- Check.findings(look.facts),
          was = Map.get(results, to_string(check)),
          was != to_string(result),
          do: "the check of #{check} was #{inspect(was)} and is now #{inspect(to_string(result))}"

    resources ++ findings
  end
end

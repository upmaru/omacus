defmodule Omacus.PlanTest do
  use ExUnit.Case, async: true
  import Omacus.InventedHost
  alias Omacus.{CLI, Config, Fixture, Install}

  @wants "/etc/systemd/system/multi-user.target.wants"
  @socket "/run/exos-router/router.sock"

  # `facts` and `paths` change what is there.
  defp computer(facts \\ %{}, paths \\ %{}) do
    fn router, asked ->
      facts = Map.merge(host(), Map.put(facts, :router, router))
      {facts, Map.merge(details(asked), Map.take(paths, asked))}
    end
  end

  defp plan(observe, args \\ ["--owner", "example"]) do
    args = ~w(setup plan --json --target exos-example-1 --domain example.internal) ++ args
    {code, out, err} = CLI.run(args, observe: observe)
    {code, if(out != "", do: JSON.decode!(out)), err}
  end

  defp save(plan) do
    path = Path.join(Fixture.directory(), "plan.json")
    File.write!(path, JSON.encode!(plan))
    path
  end

  # `answer` gets what the owner would read.
  defp review(plan, observe, answer \\ fn _ -> flunk("must not ask") end) do
    CLI.run(["setup", "review", save(plan)], observe: observe, ask: answer)
  end

  defp resource(plan, kind, name),
    do: Enum.find(plan["resources"], &(&1["kind"] == kind and &1["name"] == name))

  test "names every resource, who owns it and whether Omacus makes it" do
    assert {0, plan, ""} = plan(computer())
    assert plan["result"] == "suitable"
    assert plan["owner"] == %{"name" => "example", "uid" => 1000}

    for {kind, name, owner, mode} <- [
          {"directory", "/etc/omacus", "root", "0755"},
          {"file", "/etc/omacus/service.json", "root", "0644"},
          {"file", "/var/lib/omacus-setup.json", "root", "0644"},
          {"directory", "/var/lib/omacus", "omacus", "0700"},
          {"directory", "/run/omacus", "omacus", "0755"},
          {"file", "/etc/systemd/system/omacus.service", "root", "0644"}
        ] do
      assert %{"action" => "create", "now" => "absent", "owner" => ^owner, "mode" => ^mode} =
               resource(plan, kind, name)
    end

    for {kind, name} <- [{"package", "omacus"}, {"account", "omacus"}, {"group", "omacus"}],
        do: assert(resource(plan, kind, name)["action"] == "create")

    for {kind, name} <- [{"directory", "/etc"}, {"socket", @socket}, {"account", "example"}],
        do: assert(resource(plan, kind, name)["action"] == "keep")

    names = Enum.map(plan["resources"], &{&1["kind"], &1["name"]})
    assert names == Enum.uniq(names)
  end

  test "plans what the service itself reads and uses" do
    {0, plan, ""} = plan(computer())
    file = resource(plan, "file", Install.config())
    assert {:ok, config} = file["content"] |> JSON.decode!() |> Config.build(960)
    assert config.owner_uid == 1000
    assert config.target == "exos-example-1"
    assert config.domain == "example.internal"
    assert config.router == %{socket: @socket, uid: 950}

    unit = resource(plan, "file", "/etc/systemd/system/" <> Install.unit())["content"]
    assert unit =~ "User=#{Install.account()}\n"
    assert "/run/" <> name = Install.runtime()
    assert unit =~ "RuntimeDirectory=#{name}\n"
    assert unit =~ "\nWorkingDirectory=/\n"
    assert unit =~ "\nLimitCORE=0\n"
    assert unit =~ "ExecStart=#{Install.program()}/bin/omacusd start\n"
    refute unit =~ "SupplementaryGroups"
  end

  test "asks for the router's group only when it is needed and harmless" do
    closed = {:ok, %{type: :other, mode: 0o140660, uid: 950, gid: 951}}
    assert {0, plan, ""} = plan(computer(%{router_socket: closed}))
    unit = resource(plan, "file", "/etc/systemd/system/omacus.service")["content"]
    assert unit =~ "SupplementaryGroups=exos-router-clients\n"
    assert resource(plan, "group", "exos-router-clients")["action"] == "keep"
    assert Enum.any?(plan["trust"], &(&1 =~ "rights of the group exos-router-clients"))

    for {groups, socket} <- [
          {"incus-admin:x:951:\n", closed},
          {"exos-router-clients:x:951:\nwheel:x:951:\n", closed},
          {"example:x:1000:\n", {:ok, %{type: :other, mode: 0o140660, uid: 950, gid: 1000}}},
          {"root:x:0:\n", {:ok, %{type: :other, mode: 0o140660, uid: 950, gid: 0}}},
          {"bad name=:x:951:\n", closed},
          {"", closed},
          {"exos-router-clients:x:951:\n",
           {:ok, %{type: :other, mode: 0o140600, uid: 950, gid: 951}}}
        ] do
      observe = computer(%{router_socket: socket, groups: {:ok, groups}})
      assert {10, %{"problems" => [problem]} = report, ""} = plan(observe)
      assert problem =~ "router"
      refute Map.has_key?(report, "id")
    end
  end

  test "makes no plan when the service could reach Incus" do
    group = %{router_socket: {:ok, %{type: :other, mode: 0o140660, uid: 950, gid: 951}}}
    socket = fn mode, gid -> {:ok, %{type: :other, mode: mode, uid: 0, gid: gid}} end
    admin = "/var/lib/incus/unix.socket"

    for path <- [admin, admin <> ".user"] do
      # The router's group, which has a harmless name, also opens Incus.
      shared = %{path => socket.(0o140660, 951)}
      assert {10, %{"problems" => [problem]} = report, ""} = plan(computer(group, shared))
      assert problem =~ "needs group 951, which can connect to Incus on #{path}"
      refute Map.has_key?(report, "id")

      # Nothing is wrong if the service does not get that group, or if the group
      # cannot open Incus.
      assert {0, _, ""} = plan(computer(%{}, shared))
      assert {0, _, ""} = plan(computer(group, %{path => socket.(0o140640, 951)}))

      open = %{path => socket.(0o140666, 952)}
      assert {10, %{"problems" => [problem]}, ""} = plan(computer(%{}, open))
      assert problem =~ "every account can connect to Incus on #{path}"

      for state <- [{:error, :eacces}, {:ok, directory(%{type: :symlink, mode: 0o120777})}],
          do: assert({11, %{"problems" => [_]}, ""} = plan(computer(group, %{path => state})))

      {0, plan, ""} = plan(computer(group))
      assert resource(plan, "socket", path)["action"] == "watch"
      assert {12, "", text} = review(plan, computer(group, shared))
      assert text =~ "socket #{path} was"
    end

    assert {11, %{"problems" => [_]}, ""} = plan(computer(%{}, %{admin => {:error, :enoent}}))
    {0, plan, ""} = plan(computer(group))
    assert Enum.any?(plan["limits"], &(&1 =~ "what else the group exos-router-clients can open"))
  end

  test "makes no plan when the check blocks or something of Omacus exists" do
    omacus = "omacus:x:960:960::/:/usr/bin/nologin\n"

    for {observe, problem} <- [
          {computer(%{accounts: {:ok, "example:x:1000:1000::/:/bin/sh\n" <> omacus}}),
           "account omacus"},
          {computer(%{groups: {:ok, "omacus:x:960:\n"}}), "group omacus"},
          {computer(%{}, %{"/etc/omacus" => {:ok, directory()}}), "/etc/omacus exists"},
          {computer(%{}, %{"/var/lib/omacus" => {:ok, directory()}}), "/var/lib/omacus exists"},
          {computer(%{}, %{Install.record() => {:ok, directory()}}), "Omacus was set up already"},
          {computer(%{}, %{(Install.record() <> ".new") => {:ok, directory()}}),
           "omacus setup undo removes what it created"},
          {computer(%{}, %{"/usr/lib/omacus" => {:ok, directory()}}), "/usr/lib/omacus exists"},
          {computer(%{}, %{"/usr/lib/systemd/system/omacus.service.d" => {:ok, directory()}}),
           "/usr/lib/systemd/system/omacus.service.d exists"},
          {computer(%{}, %{@wants => {:error, :enoent}}), "does not exist"},
          {computer(%{}, %{@wants => {:ok, directory(%{type: :symlink})}}),
           "only root can change"},
          {computer(%{}, %{"/etc" => {:ok, directory(%{mode: 0o40775})}}),
           "only root can change"},
          {computer(%{}, %{"/etc" => {:ok, directory(%{uid: 1000})}}), "only root can change"}
        ] do
      assert {10, %{"problems" => problems}, ""} = plan(observe)
      assert Enum.any?(problems, &(&1 =~ problem)), inspect({problem, problems})
    end

    assert {10, report, ""} = plan(computer(%{pools: {:ok, []}}))
    assert report["result"] == "unsuitable"
    refute Map.has_key?(report, "resources")
    assert {10, _, ""} = plan(computer(%{machine: {:ok, "aarch64\n"}}))

    # Not a problem that is known, but no plan either.
    assert {11, %{"problems" => [_]}, ""} = plan(computer(%{}, %{"/etc" => {:error, :eacces}}))
  end

  # All of systemd.unit(5), written out here so that a missing one shows.
  @search ~w(/etc/systemd/system.control /run/systemd/system.control /run/systemd/transient
    /run/systemd/generator.early /etc/systemd/system /etc/systemd/system.attached
    /run/systemd/system /run/systemd/system.attached /run/systemd/generator
    /usr/local/lib/systemd/system /usr/lib/systemd/system /run/systemd/generator.late)

  test "makes no plan when systemd would read something else for the unit" do
    {0, plan, ""} = plan(computer())

    for dir <- @search, name <- ["", ".d", ".wants", ".requires", ".upholds"] do
      path = "#{dir}/omacus.service#{name}"
      observe = computer(%{}, %{path => {:ok, directory()}})
      assert {10, %{"problems" => problems}, ""} = plan(observe)
      assert "#{path} exists already, and Omacus cannot tell who made it" in problems
      assert {12, "", text} = review(plan, observe)
      assert text =~ "#{path} was \"absent\""
    end
  end

  test "shows settings for every service without refusing them" do
    {0, plan, ""} = plan(computer())
    answer = fn text -> send(self(), {:read, text}) && "no" end
    {13, _, _} = review(plan, computer(), answer)
    assert_received {:read, text}
    refute text =~ "Changes every service"

    for dir <- @search do
      path = dir <> "/service.d"
      observe = computer(%{}, %{path => {:ok, directory()}})
      assert {12, "", text} = review(plan, observe)
      assert text =~ "directory #{path} was \"absent\""

      assert {0, with_settings, ""} = plan(observe)
      assert resource(with_settings, "directory", path)["action"] == "watch"
      {13, _, _} = review(with_settings, observe, answer)
      assert_received {:read, text}
      assert text =~ "Changes every service"
      assert text =~ "  directory #{path} (directory, account 0, group 0, mode 0755)\n"

      changed = computer(%{}, %{path => {:ok, directory(%{uid: 5})}})
      assert {12, "", text} = review(with_settings, changed)
      assert text =~ "account 5"
      assert {11, _, ""} = plan(computer(%{}, %{path => {:error, :eacces}}))
    end
  end

  test "keeps an installed package of the same version only" do
    there = %{"/usr/lib/omacus" => {:ok, directory()}}
    version = String.replace(Install.version(), "-", "_")
    packages = &{:ok, ["incus-7.7.0-1", "omacus-#{&1}-1"]}
    assert {0, plan, ""} = plan(computer(%{packages: packages.(version)}, there))
    assert resource(plan, "package", "omacus")["action"] == "keep"
    assert {10, %{"problems" => [_]}, ""} = plan(computer(%{packages: packages.("9.9")}, there))
    assert {10, %{"problems" => [_]}, ""} = plan(computer(%{packages: packages.(version)}))
  end

  test "needs an owner who is a person, a target, its domain and a router" do
    observe = computer()
    assert {0, %{"owner" => %{"name" => "example"}}, ""} = plan_as(observe, 1000)
    assert {2, nil, "--owner needs" <> _} = plan_as(observe, 0)
    assert {2, nil, "--owner needs" <> _} = plan_as(observe, 1001)
    assert {10, %{"problems" => [_]}, ""} = plan(observe, ["--owner", "root"])
    assert {10, %{"problems" => [_]}, ""} = plan(observe, ["--owner", "nobody-here"])

    for args <- [["--owner", "a\nb"], ["--owner", "example", "--router", "/run/\e[2J"]],
        do: assert({2, nil, _} = plan(observe, args))

    assert {2, "", "The target" <> _} =
             CLI.run(~w(setup plan --owner example --target a/b), observe: observe)

    for domain <- [[], ["--domain", "Example.internal"], ["--domain", "example..internal"]] do
      args = ~w(setup plan --owner example --target exos-example-1) ++ domain
      assert {2, "", "--domain needs" <> _} = CLI.run(args, observe: observe)
    end

    assert {2, "", "Usage" <> _} = CLI.run(~w(setup apply), observe: observe)
  end

  defp plan_as(observe, uid) do
    args = ~w(setup plan --json --target exos-example-1 --domain example.internal)
    {code, out, err} = CLI.run(args, observe: observe, own_uid: uid)
    {code, if(out != "", do: JSON.decode!(out)), err}
  end

  test "shows what is unknown and does not let it be approved" do
    observe = computer(%{pools: {:error, :eacces}})
    assert {11, %{"result" => "unknown"} = plan, ""} = plan(observe)
    assert {11, text, "This plan cannot be approved" <> _} = review(plan, observe)
    assert text =~ "NOT KNOWN, so this plan cannot be approved:\nunknown  incus storage"
  end

  test "is approved only by the exact words for this plan" do
    observe = computer()
    {0, %{"id" => whole} = plan, ""} = plan(observe)
    id = binary_part(whole, 0, 16)
    parent = self()

    answer = fn text ->
      send(parent, {:read, text})
      "approve #{id}\n"
    end

    assert {0, out, ""} = review(plan, observe, answer)
    assert out =~ "You approved plan #{id}, and it still holds."

    assert out =~ "Nothing was changed, and your approval is not kept."
    assert_received {:read, text}
    assert text =~ "type: approve #{id}\n"

    for %{"name" => name, "action" => action} <- plan["resources"], action != "watch" do
      parts = if action == "absent", do: [Path.dirname(name), Path.basename(name)], else: [name]
      for part <- parts, do: assert(text =~ part)
    end

    for limit <- plan["limits"], do: assert(text =~ limit)

    for answer <- [
          "",
          "\n",
          "y\n",
          "yes\n",
          "approve\n",
          "approve #{id}",
          "approve #{whole}\n",
          "approve #{id} \n",
          "Approve #{id}\n",
          "approve 0000000000000000\n",
          :eof,
          {:error, :interrupted},
          :no_terminal
        ],
        do:
          assert(
            {13, "", "\nNot approved. Nothing was changed.\n"} =
              review(plan, observe, fn _ -> answer end)
          )
  end

  # Every kind of change, and what the owner is told.
  @changes [
    {"appeared", %{},
     %{"/etc/omacus" => {:ok, %{type: :directory, mode: 0o40755, uid: 0, gid: 0}}},
     "directory /etc/omacus was \"absent\""},
    {"vanished", %{}, %{@wants => {:error, :enoent}}, "#{@wants} was \"directory,"},
    {"other type", %{}, %{@wants => {:ok, %{type: :regular, mode: 0o100755, uid: 0, gid: 0}}},
     "now \"file,"},
    {"link", %{}, %{@wants => {:ok, %{type: :symlink, mode: 0o120777, uid: 0, gid: 0}}},
     "now \"link,"},
    {"owner", %{}, %{"/etc" => {:ok, %{type: :directory, mode: 0o40755, uid: 5, gid: 0}}},
     "account 5"},
    {"group", %{}, %{"/etc" => {:ok, %{type: :directory, mode: 0o40755, uid: 0, gid: 5}}},
     "group 5"},
    {"mode", %{}, %{"/etc" => {:ok, %{type: :directory, mode: 0o40700, uid: 0, gid: 0}}},
     "mode 0700"},
    {"unreadable", %{}, %{"/etc" => {:error, :eacces}}, "could not be read"},
    {"router account",
     %{router_socket: {:ok, %{type: :other, mode: 0o140666, uid: 949, gid: 951}}}, %{},
     "socket #{@socket}"},
    {"router gone", %{router_socket: {:error, :enoent}}, %{}, "now \"absent\""},
    {"owner's account", %{accounts: {:ok, "example:x:1001:1001::/:/bin/sh\n"}}, %{}, "ID 1001"},
    {"new account", %{accounts: {:ok, "example:x:1000:1000::/:/bin/sh\nomacus:x:9:9::/:/\n"}},
     %{}, "account omacus was \"absent\""},
    {"package", %{packages: {:ok, ["incus-7.7.0-1", "omacus-1.0-1"]}}, %{}, "package omacus"},
    {"finding", %{pools: {:ok, []}}, %{}, "check of incus_storage"},
    {"finding unknown", %{pools: {:error, :eacces}}, %{}, "check of incus_storage"}
  ]

  for {name, facts, paths, expected} <- @changes do
    test "does not hold after a change: #{name}" do
      {0, plan, ""} = plan(computer())
      changed = computer(unquote(Macro.escape(facts)), unquote(Macro.escape(paths)))
      assert {12, "", text} = review(plan, changed)
      assert text =~ unquote(expected)
      assert text =~ "Nothing was changed."
      assert text =~ "Make a new plan."
    end
  end

  test "is looked at again after the owner agreed" do
    {0, %{"id" => id} = plan, ""} = plan(computer())
    {:ok, now} = Agent.start_link(fn -> computer() end)
    observe = fn router, paths -> Agent.get(now, & &1).(router, paths) end

    answer = fn _ ->
      Agent.update(now, fn _ -> computer(%{}, %{"/etc/omacus" => {:ok, directory()}}) end)
      "approve #{binary_part(id, 0, 16)}\n"
    end

    assert {12, "", text} = review(plan, observe, answer)
    assert text =~ "/etc/omacus"
  end

  test "still holds after a change that does not matter to it" do
    {0, %{"id" => id} = plan, ""} = plan(computer())
    changed = computer(%{bridges: {:ok, ["another0"]}, containers: {:ok, ["new_one"]}})
    assert {0, %{"id" => ^id}, ""} = plan(changed)
    assert {0, _, ""} = review(plan, changed, fn _ -> "approve #{binary_part(id, 0, 16)}\n" end)
  end

  test "an edited plan is refused" do
    {0, plan, ""} = plan(computer())

    for edited <- [
          %{plan | "target" => "exos-example-2"},
          %{plan | "domain" => "other.internal"},
          %{plan | "id" => "0000000000000000"},
          %{plan | "trust" => []},
          %{plan | "resources" => tl(plan["resources"])},
          Map.put(plan, "extra", true),
          put_in(plan, ["router", "uid"], 1)
        ],
        do: assert({12, "", _} = review(edited, computer()))

    blocked = %{"check" => "incus_storage", "result" => "blocks"}
    others = Enum.reject(plan["findings"], &(&1["check"] == "incus_storage"))
    edited = %{plan | "findings" => [blocked | others]}
    assert {12, "", text} = review(edited, computer(%{pools: {:ok, []}}))
    assert text =~ "the plan was edited"

    for broken <- [
          %{},
          [],
          Map.delete(plan, "id"),
          %{plan | "resources" => [1]},
          %{plan | "owner" => nil},
          Map.delete(plan, "domain")
        ],
        do: assert({14, "", _} = review(broken, computer()))

    assert {14, "", _} = CLI.run(["setup", "review", "/nowhere"], [])
    assert {14, "", _} = CLI.run(["setup", "review", "/dev/null"], [])
  end
end

defmodule Omacus.SetupTest do
  use ExUnit.Case, async: true
  import Omacus.Fixture
  alias Omacus.CLI
  alias Omacus.Setup.{Check, Host}

  @router "/run/exos-router/router.sock"
  @listening "Num RefCount Protocol Flags Type St Inode Path\n" <>
               "0: 00000002 00000000 00010000 0001 01 98 /var/lib/incus/unix.socket\n" <>
               "0: 00000002 00000000 00010000 0001 01 99 #{@router}\n"

  # An invented host on which every fact is as it should be.
  defp host(machine \\ "x86_64") do
    directory = %{type: :directory, mode: 0o40755, uid: 0}

    %{
      build: "#{machine}-unknown-linux-gnu",
      machine: {:ok, machine <> "\n"},
      distribution: {:ok, ~s(NAME="Omarchy"\nID=omarchy\nID_LIKE=arch\nVERSION_ID="4.0.0"\n)},
      systemd: {:ok, directory},
      kernel: {:ok, "6.12.0-example\n"},
      controllers: {:ok, "cpuset cpu io memory pids\n"},
      namespaces: {:ok, ~w(cgroup ipc mnt net pid time user uts)},
      user_namespaces: {:ok, "1000\n"},
      seccomp: {:ok, "kill_process errno allow\n"},
      security_modules: {:ok, "capability,landlock,yama\n"},
      mounts: {:ok, "/dev/sda / ext4 rw,relatime 0 0\n"},
      state_directories: [{"/var", {:ok, directory}}, {"/var/lib", {:ok, directory}}],
      packages: {:ok, ~w(bash-5.3-1 incus-7.7.0-1 incus-ui-1.0-1)},
      incus_service: {:ok, "populated 1\nfrozen 0\n"},
      pools: {:ok, ["example"]},
      containers: {:ok, ~w(one other-project_two)},
      virtual_machines: {:ok, ["other-project_three"]},
      bridges: {:ok, ["examplebr0"]},
      accounts: {:ok, "root:x:0:0::/:/bin/sh\nexample:x:1000:1000::/:/bin/sh\n"},
      router: @router,
      router_socket: {:ok, %{type: :other, mode: 0o140660, uid: 950}},
      router_parents: [
        {"/", {:ok, directory}},
        {"/run", {:ok, directory}},
        {"/run/exos-router", {:ok, %{directory | uid: 950}}}
      ],
      sockets: {:ok, @listening}
    }
  end

  defp judge(facts) do
    findings = Check.findings(facts)
    {Check.result(findings), Map.new(findings, &{&1.check, &1})}
  end

  defp replace_parent(facts, dir, changes) do
    parents =
      for {path, {:ok, stat}} <- facts.router_parents,
          do: {path, {:ok, if(path == dir, do: Map.merge(stat, changes), else: stat)}}

    %{facts | router_parents: parents}
  end

  test "accepts x86-64 and ARM64 Omarchy" do
    for machine <- ["x86_64", "aarch64"] do
      {result, findings} = judge(host(machine))
      assert result == :suitable
      assert findings.architecture.found == machine
      assert findings.incus.found == "Incus 7.7.0-1, listening"
      assert findings.incus_projects.found =~ "projects default, other-project."
      assert findings.networking.found == "bridges examplebr0"
      for {_, finding} <- findings, do: assert(finding.why != "")
    end
  end

  test "names what blocks setup" do
    good = host()

    memory =
      "/dev/sda / ext4 rw 0 0\n/dev/sdb /var/lib ext4 rw 0 0\ntmpfs /var/lib tmpfs rw 0 0\n"

    for {check, found, facts} <- [
          {:architecture, "riscv64", %{good | machine: {:ok, "riscv64\n"}}},
          {:architecture, "but this Omacus is for aarch64",
           %{good | build: "aarch64-unknown-linux-gnu"}},
          {:distribution, "arch", %{good | distribution: {:ok, "ID=arch\n"}}},
          {:distribution, "ubuntu 24.04",
           %{good | distribution: {:ok, ~s(ID=ubuntu\nID_LIKE=omarchy\nVERSION_ID="24.04"\n)}}},
          {:service_manager, "not running", %{good | systemd: {:error, :enoent}}},
          {:kernel, "6.11.9", %{good | kernel: {:ok, "6.11.9\n"}}},
          {:kernel, "5.15.0", %{good | kernel: {:ok, "5.15.0\n"}}},
          {:confinement, "controllers", %{good | controllers: {:error, :enoent}}},
          {:confinement, "pids", %{good | controllers: {:ok, "cpuset io memory"}}},
          {:confinement, "turned off", %{good | user_namespaces: {:ok, "0\n"}}},
          {:storage, "memory", %{good | mounts: {:ok, memory}}},
          {:storage, "read-only", %{good | mounts: {:ok, "/dev/sda / ext4 ro 0 0\n"}}},
          {:incus, "no Incus package", %{good | packages: {:ok, ["incus-ui-1.0-1"]}}},
          {:incus_storage, "no storage pool", %{good | pools: {:ok, []}}},
          {:incus_storage, "no storage pool", %{good | pools: {:error, :enoent}}},
          {:router, "/run/exos-router does not exist",
           %{good | router_parents: [{"/run/exos-router", {:error, :enoent}}]}},
          {:router, "does not exist", %{good | router_socket: {:error, :enoent}}},
          {:router, "is no socket",
           %{good | router_socket: {:ok, %{type: :regular, mode: 0o100644, uid: 950}}}},
          {:router, "belongs to a person", with_router_owner(good, 1000)},
          {:router, "can change /run", replace_parent(good, "/run", %{mode: 0o41777})},
          {:router, "is not a real directory", replace_parent(good, "/run", %{type: :symlink})},
          {:router, "another account", replace_parent(good, "/run/exos-router", %{uid: 951})}
        ] do
      {result, findings} = judge(facts)
      assert result == :unsuitable
      assert findings[check].result == :blocks
      assert findings[check].found =~ found
      assert Enum.count(findings, fn {_, finding} -> finding.result != :ok end) == 1
    end
  end

  defp with_router_owner(facts, uid) do
    {:ok, socket} = facts.router_socket
    facts = %{facts | router_socket: {:ok, %{socket | uid: uid}}}
    replace_parent(facts, "/run/exos-router", %{uid: uid})
  end

  test "never passes what it could not read" do
    good = host()

    for {check, fact} <- [
          architecture: :machine,
          distribution: :distribution,
          service_manager: :systemd,
          kernel: :kernel,
          confinement: :controllers,
          confinement: :namespaces,
          confinement: :seccomp,
          confinement: :user_namespaces,
          storage: :mounts,
          networking: :bridges,
          incus: :packages,
          incus_storage: :pools,
          incus_projects: :containers,
          incus_projects: :virtual_machines,
          incus: :sockets,
          router: :accounts,
          router: :router_socket,
          router: :sockets
        ] do
      {result, findings} = judge(%{good | fact => {:error, :eacces}})
      assert {fact, result, findings[check].result} == {fact, :unknown, :unknown}
    end

    # None can be told apart from a good host by reading alone.
    assert {:unknown, findings} = judge(%{good | sockets: {:ok, "Num RefCount Protocol\n"}})
    assert findings.router.result == :unknown
    assert {:unknown, _} = judge(%{good | mounts: {:ok, "overlay / overlay rw 0 0\n"}})
    assert {:unknown, _} = judge(%{good | kernel: {:ok, "example\n"}})
  end

  test "an Incus that is stopped blocks, and one its socket can start does not" do
    router_only = String.replace(@listening, ~r/.*unix.socket\n/, "")

    for {sockets, service, result} <- [
          {@listening, {:error, :enoent}, :ok},
          {@listening, {:ok, "populated 0\n"}, :ok},
          {router_only, {:error, :enoent}, :blocks},
          {router_only, {:ok, "populated 0\nfrozen 0\n"}, :blocks},
          {router_only, {:ok, "populated 1\n"}, :unknown},
          {router_only, {:error, :eacces}, :unknown}
        ] do
      {_, findings} = judge(%{host() | sockets: {:ok, sockets}, incus_service: service})
      assert {sockets, service, findings.incus.result} == {sockets, service, result}
    end
  end

  test "does not guess the file system behind a link" do
    {root, _} = tree()
    File.mkdir_p!(root <> "/memory")
    File.rename!(root <> "/var/lib", root <> "/memory/lib")
    File.ln_s!("../memory/lib", root <> "/var/lib")
    assert {11, "unknown", %{"storage" => "unknown", "incus" => "ok"}} = check(root)

    unreadable = [{"/var", {:ok, %{type: :directory}}}, {"/var/lib", {:error, :eacces}}]
    assert {:unknown, _} = judge(%{host() | state_directories: unreadable})
  end

  test "an unknown finding does not hide one that blocks" do
    facts = %{host() | pools: {:error, :eacces}, packages: {:ok, []}}
    assert {:unsuitable, %{incus_storage: %{result: :unknown}}} = judge(facts)
  end

  test "names from the computer cannot control the terminal" do
    {_, findings} = judge(%{host() | bridges: {:ok, ["br\e[2J", <<255>>]}})
    refute findings.networking.found =~ "\e"
    assert JSON.encode!(findings.networking.found)
  end

  # The same as files, with real sockets that nothing may connect to.
  defp tree do
    root = directory()

    files = %{
      "proc/sys/kernel/arch" => "x86_64\n",
      "proc/sys/kernel/osrelease" => "6.12.0-example\n",
      "proc/sys/kernel/seccomp/actions_avail" => "errno allow\n",
      "proc/sys/user/max_user_namespaces" => "1000\n",
      "proc/self/mounts" => "/dev/sda / ext4 rw 0 0\n",
      "proc/net/unix" => @listening,
      "sys/fs/cgroup/cgroup.controllers" => "cpuset io memory pids\n",
      "sys/class/net/lo/address" => "",
      "sys/class/net/examplebr0/bridge/bridge_id" => "",
      "etc/os-release" => "ID=omarchy\n",
      "etc/passwd" => "root:x:0:0::/:/bin/sh\n",
      "var/lib/pacman/local/incus-7.7.0-1/desc" => "",
      "var/lib/incus/storage-pools/example/x" => "",
      "var/lib/incus/containers/one" => ""
    }

    for {path, text} <- files, do: write!(root, path, text)

    for name <- ~w(cgroup ipc mnt net pid user uts), do: write!(root, "proc/self/ns/#{name}", "")
    File.mkdir_p!(root <> "/run/systemd/system")
    File.mkdir_p!(root <> "/run/exos-router")
    for dir <- ["/run", "/run/exos-router"], do: File.chmod!(root <> dir, 0o755)

    listeners = [listen(root <> @router), listen(root <> "/var/lib/incus/unix.socket")]
    {root, listeners}
  end

  defp write!(root, path, text) do
    path = Path.join(root, path)
    File.mkdir_p!(Path.dirname(path))
    File.write!(path, text)
  end

  # Everything except the time of last access, which reading may change.
  defp snapshot(root) do
    for path <- [root | Path.wildcard(root <> "/**", match_dot: true)], into: %{} do
      stat = path |> File.lstat!(time: :posix) |> Map.delete(:atime)
      {path, {stat, if(stat.type == :regular, do: File.read!(path))}}
    end
  end

  defp check(root, args \\ []) do
    opts = [root: root, build: "x86_64-unknown-linux-gnu"]
    {code, out, ""} = CLI.run(["setup", "check", "--json"] ++ args, opts)
    %{"result" => result, "findings" => findings} = JSON.decode!(out)
    {code, result, Map.new(findings, &{&1["check"], &1["result"]})}
  end

  test "reads a computer without changing it or connecting to anything" do
    {root, listeners} = tree()
    before = snapshot(root)
    assert {0, "suitable", _} = check(root)
    assert snapshot(root) == before

    for listener <- listeners,
        do: assert({:error, :timeout} = :socket.accept(listener, 0))
  end

  test "changes nothing on a computer that lacks everything either" do
    root = directory()
    before = snapshot(root)
    assert {10, "unsuitable", findings} = check(root)
    assert findings["incus_storage"] == "blocks"
    assert findings["router"] == "blocks"
    refute "ok" in Map.values(Map.drop(findings, ["incus_projects"]))
    assert snapshot(root) == before
  end

  test "says when it was not allowed to look" do
    {root, _} = tree()
    File.chmod!(root <> "/var/lib/incus/storage-pools", 0o111)
    assert {11, "unknown", %{"incus_storage" => "unknown", "router" => "ok"}} = check(root)
    File.chmod!(root <> "/run/exos-router", 0o600)
    assert {11, "unknown", %{"router" => "unknown"}} = check(root)

    for dir <- ["/run/exos-router", "/var/lib/incus/storage-pools"],
        do: File.chmod!(root <> dir, 0o755)
  end

  test "looks at another router path when asked" do
    {root, _} = tree()

    assert {10, "unsuitable", %{"router" => "blocks"}} =
             check(root, ["--router", "/run/other.sock"])

    assert Host.facts(root: root).router == @router
  end

  test "is readable without --json and explains wrong arguments" do
    {root, _} = tree()
    opts = [root: root, build: "x86_64-unknown-linux-gnu"]
    assert {0, "ok       architecture: x86_64\n" <> rest, ""} = CLI.run(["setup", "check"], opts)
    assert rest =~ "Omacus can be set up on this computer.\n"
    assert {2, "", "--router needs an absolute" <> _} = CLI.run(~w(setup check --router run/x))

    for args <- [~w(setup), ~w(setup check x), ~w(setup check --fix)],
        do: assert({2, "", "Usage:" <> _} = CLI.run(args))
  end
end

defmodule Omacus.InventedHost do
  @moduledoc "Facts about computers that do not exist, for `Omacus.Setup`."

  @router "/run/exos-router/router.sock"
  @listening "Num RefCount Protocol Flags Type St Inode Path\n" <>
               "0: 00000002 00000000 00010000 0001 01 98 /var/lib/incus/unix.socket\n" <>
               "0: 00000002 00000000 00010000 0001 01 99 #{@router}\n"

  # What `Omacus.Setup.Plan` expects to exist.
  @directories ~w(/ /etc /etc/systemd /etc/systemd/system) ++
                 ~w(/etc/systemd/system/multi-user.target.wants /run /usr /usr/lib /var /var/lib)

  def listening, do: @listening

  @doc "Every fact is as it should be."
  def host(machine \\ "x86_64") do
    directory = directory()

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
      groups: {:ok, "root:x:0:\nexos-router-clients:x:951:\nexample:x:1000:\n"},
      router: @router,
      router_socket: {:ok, %{type: :other, mode: 0o140666, uid: 950, gid: 951}},
      router_parents: [
        {"/", {:ok, directory}},
        {"/run", {:ok, directory}},
        {"/run/exos-router", {:ok, %{directory | uid: 950, gid: 951}}}
      ],
      sockets: {:ok, @listening}
    }
  end

  @doc "What is at each path when nothing of Omacus is there yet."
  def details(paths) do
    Map.new(paths, fn
      "/var/lib/incus/unix.socket" = path ->
        {path, {:ok, %{type: :other, mode: 0o140660, uid: 0, gid: 952}}}

      path ->
        {path, if(path in @directories, do: {:ok, directory()}, else: {:error, :enoent})}
    end)
  end

  def directory(changes \\ %{}),
    do: Map.merge(%{type: :directory, mode: 0o40755, uid: 0, gid: 0}, changes)
end

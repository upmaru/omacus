defmodule Omacus.Setup.Host do
  @moduledoc """
  Facts about a computer for `Omacus.Setup.Check`, which decides what they mean.

  This only reads files, directory listings and file details. It runs no
  command and opens no socket, because connecting to one can start the program
  behind it. What cannot be read stays an error, so it is never taken for an
  answer.
  """

  @doc "Where ExOS puts its router, unless told otherwise."
  def router, do: "/run/exos-router/router.sock"

  @doc """
  Every fact is `{:ok, value}` or `{:error, reason}`, except the router's path
  and `build`, the machine this program was built for. Tests pass another `root`.
  """
  def facts(opts \\ []) do
    root = Keyword.get(opts, :root, "/")
    router = Keyword.get(opts, :router, router())
    read = fn path -> File.read(at(root, path)) end
    list = fn path -> File.ls(at(root, path)) end
    stat = fn path -> File.lstat(at(root, path)) end

    %{
      build: Keyword.get_lazy(opts, :build, &build/0),
      machine: read.("/proc/sys/kernel/arch"),
      distribution: read.("/etc/os-release"),
      systemd: stat.("/run/systemd/system"),
      kernel: read.("/proc/sys/kernel/osrelease"),
      controllers: read.("/sys/fs/cgroup/cgroup.controllers"),
      namespaces: list.("/proc/self/ns"),
      user_namespaces: read.("/proc/sys/user/max_user_namespaces"),
      seccomp: read.("/proc/sys/kernel/seccomp/actions_avail"),
      security_modules: read.("/sys/kernel/security/lsm"),
      mounts: read.("/proc/self/mounts"),
      state_directories: for(path <- ["/var", "/var/lib"], do: {path, stat.(path)}),
      packages: list.("/var/lib/pacman/local"),
      incus_service: read.("/sys/fs/cgroup/system.slice/incus.service/cgroup.events"),
      pools: list.("/var/lib/incus/storage-pools"),
      containers: list.("/var/lib/incus/containers"),
      virtual_machines: list.("/var/lib/incus/virtual-machines"),
      bridges: bridges(root),
      accounts: read.("/etc/passwd"),
      groups: read.("/etc/group"),
      router: router,
      router_socket: stat.(router),
      # From the top, so the first one that is wrong explains the rest.
      router_parents: router |> parents() |> Enum.map(&{&1, stat.(&1)}),
      sockets: read.("/proc/net/unix")
    }
  end

  @doc "What is at each path, without following a link there."
  def details(paths), do: Map.new(paths, &{&1, File.lstat(&1)})

  @doc "The versions of a package among the names pacman gives its directories."
  def versions(packages, name) do
    for package <- Enum.sort(packages),
        [version] <-
          [Regex.run(~r/\A#{name}-([^-]+-[^-]+)\z/, package, capture: :all_but_first)],
        do: version
  end

  defp build, do: to_string(:erlang.system_info(:system_architecture))

  defp bridges(root) do
    with {:ok, names} <- File.ls(at(root, "/sys/class/net")),
         do: {:ok, Enum.filter(names, &File.dir?(at(root, "/sys/class/net/#{&1}/bridge")))}
  end

  @doc "Every directory above `path`, from the top."
  def parents(path) do
    path
    |> Path.dirname()
    |> Stream.iterate(&Path.dirname/1)
    |> Enum.reduce_while([], fn
      "/", above -> {:halt, ["/" | above]}
      dir, above -> {:cont, [dir | above]}
    end)
  end

  defp at("/", path), do: path
  defp at(root, path), do: root <> path
end

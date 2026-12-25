defmodule Omacus.Setup.Check do
  @moduledoc """
  Decides from the facts of `Omacus.Setup.Host` whether Omacus can be set up.

  A finding is `:ok`, `:blocks` or `:unknown`. Whatever could not be read is
  `:unknown`, never `:ok`. The reasons are in `docs/setup-check.md`.
  """
  import Bitwise
  alias Omacus.Local

  @machines ~w(x86_64 aarch64)
  # What Incus 7.7 documents as its requirements.
  @kernel {6, 12}
  @controllers ~w(cpuset io memory pids)
  @namespaces ~w(cgroup ipc mnt net pid user uts)
  @incus_socket "/var/lib/incus/unix.socket"

  @doc "One finding for each part of the host, as `%{check, result, found, why}`."
  def findings(facts) do
    for {check, judge} <- [
          architecture: &architecture/1,
          distribution: &distribution/1,
          service_manager: &service_manager/1,
          kernel: &kernel/1,
          confinement: &confinement/1,
          storage: &storage/1,
          networking: &networking/1,
          incus: &incus/1,
          incus_storage: &incus_storage/1,
          incus_projects: &incus_projects/1,
          router: &router/1
        ] do
      {result, found, why} = judge.(facts)
      %{check: check, result: result, found: printable(found), why: why}
    end
  end

  @doc "`:suitable` only if every finding is `:ok`. One that blocks outweighs an unknown one."
  def result(findings) do
    results = Enum.map(findings, & &1.result)

    cond do
      :blocks in results -> :unsuitable
      :unknown in results -> :unknown
      true -> :suitable
    end
  end

  defp architecture(%{machine: {:ok, text}, build: build}) do
    machine = String.trim(text)
    built_for = build |> String.split("-") |> hd()

    cond do
      machine not in @machines ->
        {:blocks, machine, "Omacus supports x86_64 and aarch64."}

      machine != built_for ->
        {:blocks, "#{machine}, but this Omacus is for #{built_for}",
         "Setup installs only the build that matches the computer."}

      true ->
        {:ok, machine, "Omacus supports it and this build matches."}
    end
  end

  defp architecture(%{machine: error}), do: unread("the architecture", error)

  defp distribution(%{distribution: {:ok, text}}) do
    values =
      for line <- String.split(text, "\n"),
          [key, value] <- [String.split(line, "=", parts: 2)],
          into: %{},
          do: {key, String.trim(value, "\"")}

    found = String.trim("#{values["ID"] || "no ID"} #{values["VERSION_ID"]}")

    if values["ID"] == "omarchy",
      do: {:ok, found, "Omacus is packaged for Omarchy."},
      else: {:blocks, found, "Only Omarchy is supported."}
  end

  defp distribution(%{distribution: error}), do: unread("the distribution", error)

  defp service_manager(%{systemd: {:ok, %{type: :directory}}}),
    do: {:ok, "systemd", "The service runs as a systemd unit."}

  defp service_manager(%{systemd: {:error, reason}}) when reason not in [:enoent, :enotdir],
    do: unread("the service manager", {:error, reason})

  defp service_manager(_),
    do: {:blocks, "systemd is not running", "The service runs as a systemd unit."}

  defp kernel(%{kernel: {:ok, text}}) do
    {major, minor} = @kernel
    why = "Incus needs Linux #{major}.#{minor} or later."

    case Regex.run(~r/\A(\d+)\.(\d+)/, text, capture: :all_but_first) do
      [a, b] ->
        new? = {String.to_integer(a), String.to_integer(b)} >= @kernel
        {if(new?, do: :ok, else: :blocks), String.trim(text), why}

      nil ->
        {:unknown, "a version that cannot be compared: #{String.trim(text)}", why}
    end
  end

  defp kernel(%{kernel: error}), do: unread("the kernel version", error)

  # AppArmor is optional for Incus, and Omarchy does not turn it on.
  defp confinement(facts) do
    parts = [
      missing(facts.controllers, "cgroup v2 controllers", &String.split/1, @controllers),
      missing(facts.namespaces, "namespaces", & &1, @namespaces),
      missing(facts.seccomp, "seccomp actions", &String.split/1, ["errno"]),
      user_namespaces(facts.user_namespaces)
    ]

    why = "Workloads are separated from the computer by these parts of the kernel."

    case {for({:missing, text} <- parts, do: text), for({:unread, text} <- parts, do: text)} do
      {[], []} -> {:ok, "cgroup v2, namespaces, seccomp#{app_armor(facts)}", why}
      {[], unread} -> {:unknown, "could not read #{Enum.join(unread, ", ")}", why}
      {missing, _} -> {:blocks, "missing #{Enum.join(missing, ", ")}", why}
    end
  end

  defp missing({:ok, value}, name, parse, needed) do
    case needed -- parse.(value) do
      [] -> :present
      absent -> {:missing, "#{name} #{Enum.join(absent, " ")}"}
    end
  end

  defp missing({:error, reason}, name, _, _) when reason in [:enoent, :enotdir],
    do: {:missing, name}

  defp missing({:error, _}, name, _, _), do: {:unread, name}

  defp user_namespaces({:ok, text}) do
    case Integer.parse(text) do
      {0, _} -> {:missing, "user namespaces, which are turned off"}
      {count, _} when count > 0 -> :present
      _ -> {:unread, "the user namespace limit"}
    end
  end

  defp user_namespaces(_), do: {:unread, "the user namespace limit"}

  defp app_armor(%{security_modules: {:ok, text}}) do
    if "apparmor" in String.split(String.trim(text), ","),
      do: ", AppArmor",
      else: ", without AppArmor"
  end

  defp app_armor(_), do: ""

  # The service keeps its key and receipts below /var/lib.
  defp storage(%{state_directories: directories} = facts) do
    Enum.find_value(directories, fn
      {_, {:ok, %{type: :directory}}} ->
        nil

      {path, {:ok, _}} ->
        {:unknown, "#{path} is a link, so its file system is not known",
         "The service's key and receipts must survive a restart."}

      {path, error} ->
        unread(path, error)
    end) || mounted(facts)
  end

  defp mounted(%{mounts: {:ok, text}}) do
    why = "The service's key and receipts must survive a restart."

    mounts =
      for line <- String.split(text, "\n"),
          [_, dir, type, options | _] <- [String.split(line, " ")],
          dir in ["/", "/var", "/var/lib"],
          do: {byte_size(dir), type, String.split(options, ",")}

    # Of two mounts on one directory, the later one is in use.
    case mounts |> Enum.reverse() |> Enum.max_by(&elem(&1, 0), fn -> nil end) do
      nil -> {:unknown, "/var/lib is on no known file system", why}
      {_, type, _} when type in ~w(tmpfs ramfs) -> {:blocks, "/var/lib is in memory", why}
      {_, "overlay", _} -> {:unknown, "/var/lib is on an overlay, which may be temporary", why}
      {_, type, options} -> writable("/var/lib on #{type}", "ro" in options, why)
    end
  end

  defp mounted(%{mounts: error}), do: unread("the mounted file systems", error)

  defp writable(found, true, why), do: {:blocks, found <> ", read-only", why}
  defp writable(found, false, why), do: {:ok, found, why}

  defp networking(%{bridges: {:ok, bridges}}) do
    found = if bridges == [], do: "no bridges", else: "bridges #{names(bridges)}"
    {:ok, found, "Omacus needs no network of its own. Setup leaves these as they are."}
  end

  defp networking(%{bridges: error}), do: unread("the network bridges", error)

  defp incus(%{packages: {:ok, packages}} = facts) do
    versions =
      for package <- packages,
          [version] <- [Regex.run(~r/\Aincus-([^-]+-[^-]+)\z/, package, capture: :all_but_first)],
          do: version

    case versions do
      [version | _] ->
        available(version, facts)

      [] ->
        {:blocks, "no Incus package",
         "Omacus needs an existing Incus. Setup does not install it."}
    end
  end

  # Another distribution has no pacman, so this says nothing about Incus.
  defp incus(%{packages: error}), do: unread("the installed packages", error)

  # Either the daemon listens, or systemd does and starts the daemon when needed.
  defp available(version, facts) do
    why = "ExOS runs work in an existing Incus. Setup neither installs nor starts it."

    cond do
      listening?(facts.sockets, @incus_socket) ->
        {:ok, "Incus #{version}, listening", why}

      match?({:ok, _}, facts.sockets) and stopped?(facts.incus_service) ->
        {:blocks, "Incus #{version} is stopped", why}

      true ->
        {:unknown, "Incus #{version}, but not whether it is available", why}
    end
  end

  defp stopped?({:ok, text}), do: text =~ ~r/^populated 0$/m
  defp stopped?({:error, reason}), do: reason in [:enoent, :enotdir]

  # Incus keeps a directory for each pool, whatever its driver.
  defp incus_storage(%{pools: {:ok, [_ | _] = pools}}),
    do: {:ok, "pools #{names(pools)}", "Incus has been initialized. Setup leaves these alone."}

  defp incus_storage(%{pools: {:error, reason}}) when reason not in [:enoent, :enotdir],
    do: unread("the Incus storage pools", {:error, reason})

  defp incus_storage(_),
    do: {:blocks, "no storage pool", "Incus is not initialized. Setup does not do that for you."}

  # Incus puts `project_` before the name of an instance outside `default`, and
  # allows no underscore in either name.
  defp incus_projects(%{containers: containers, virtual_machines: machines}) do
    with {:ok, a} <- absent_as_empty(containers), {:ok, b} <- absent_as_empty(machines) do
      projects =
        for name <- a ++ b, uniq: true do
          case String.split(name, "_", parts: 2) do
            [project, _] -> project
            [_] -> "default"
          end
        end

      found =
        if projects == [], do: "no instances", else: "instances in projects #{names(projects)}"

      {:ok, found <> ". A project without instances does not show here",
       "Setup leaves existing projects alone."}
    else
      error -> unread("the Incus projects", error)
    end
  end

  defp absent_as_empty({:error, reason}) when reason in [:enoent, :enotdir], do: {:ok, []}
  defp absent_as_empty(other), do: other

  @router_why "Omacus reaches ExOS only through this socket, so no other account may replace it."

  defp router(facts) do
    with :ok <- router_parents(facts.router_parents),
         {:ok, socket} <- router_socket(facts),
         :ok <- router_owner(socket, facts) do
      if listening?(facts.sockets, facts.router) do
        {:ok, "#{facts.router}, account #{socket.uid}",
         "Its path is safe. This check does not connect, so the service still has to verify " <>
           "who answers."}
      else
        {:unknown, "#{facts.router} exists, but nothing is seen listening on it",
         "This check does not connect to find out, because that could start a program."}
      end
    end
  end

  defp router_parents(parents) do
    Enum.find_value(parents, :ok, fn
      {_, {:ok, %{type: :directory, mode: mode}}} when (mode &&& 0o022) == 0 -> nil
      {dir, {:ok, %{type: :directory}}} -> unsafe("other accounts can change #{dir}")
      {dir, {:ok, _}} -> unsafe("#{dir} is not a real directory")
      {dir, {:error, :enoent}} -> no_router(dir)
      {dir, error} -> unread(dir, error)
    end)
  end

  defp router_socket(%{router: path, router_socket: result}) do
    case result do
      {:ok, stat} -> if Local.socket_file?(stat), do: result, else: unsafe("#{path} is no socket")
      {:error, :enoent} -> no_router(path)
      error -> unread(path, error)
    end
  end

  # An agent runs under a person's account, so that account cannot own the router.
  defp router_owner(%{uid: uid}, %{accounts: {:ok, accounts}} = facts) do
    stranger =
      Enum.find(facts.router_parents, fn {_, {:ok, stat}} ->
        not Local.safe_directory?(stat, [0, uid])
      end)

    cond do
      stranger != nil -> unsafe("#{elem(stranger, 0)} belongs to another account")
      person?(uid, accounts) -> unsafe("#{facts.router} belongs to a person, account #{uid}")
      true -> :ok
    end
  end

  defp router_owner(_, %{accounts: error}), do: unread("the local accounts", error)

  defp person?(uid, accounts) do
    uid >= 1000 and
      Enum.any?(String.split(accounts, "\n"), &match?([_, _, ^uid | _], account(&1)))
  end

  defp account(line) do
    with [name, password, uid | rest] <- String.split(line, ":"),
         {uid, ""} <- Integer.parse(uid),
         do: [name, password, uid | rest]
  end

  # Linux lists a socket under the name it was bound to and only in the same
  # network namespace, so one that is missing here may still be in use.
  defp listening?({:ok, text}, path) do
    Enum.any?(String.split(text, "\n"), fn line ->
      match?([_, _, _, "00010000", _, _, _, ^path], String.split(line, " ", trim: true, parts: 8))
    end)
  end

  defp listening?(_, _), do: false

  defp unsafe(found), do: {:blocks, found, @router_why}
  defp no_router(path), do: {:blocks, "#{path} does not exist", "ExOS must already be set up."}

  defp unread(what, {:error, reason}) do
    why =
      if reason in [:eacces, :eperm],
        do: "This account may not read it. Root may.",
        else: "Without it, Omacus cannot tell whether setup would work."

    {:unknown, "could not read #{what}: #{:file.format_error(reason)}", why}
  end

  defp names(names), do: names |> Enum.sort() |> Enum.join(", ")

  # Names come from the computer. Keep them from controlling the terminal.
  defp printable(text),
    do: text |> String.replace_invalid() |> String.replace(~r/[[:cntrl:]]/u, "?")
end

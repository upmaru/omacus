defmodule Omacus.Setup.Machine do
  @moduledoc """
  The only code of Omacus that changes a computer outside of the service's own
  directories.

  Every change first checks that this program is the installed package and runs as
  root. There is no option for that, so a test or a build in somebody's directory
  cannot change the computer it runs on, however it is called.
  """
  import Bitwise
  alias Omacus.{Install, Local}

  @tools ~w(mv useradd userdel groupdel systemctl)
  @directories ["/usr/bin", "/usr/sbin"]
  @variable "OMACUS_SETUP"

  @doc "Whether this program may change anything here."
  def allowed do
    cond do
      Local.own_uid() != 0 ->
        {:error, "Only root can do this."}

      not String.starts_with?("#{:code.lib_dir(:omacus)}", Install.program() <> "/") ->
        {:error,
         "This only works from the installed omacus package in #{Install.program()}, and this " <>
           "command runs from elsewhere. Setup cannot install the package."}

      not safe_umask?() ->
        {:error, "The umask would let other accounts change new files."}

      missing = Enum.find(@tools, &(tool(&1) == nil)) ->
        {:error, "The program #{missing} is missing."}

      true ->
        :ok
    end
  end

  # New files have their final mode only a moment later.
  defp safe_umask? do
    [_, mask] = Regex.run(~r/^Umask:\s+([0-7]+)/m, File.read!("/proc/self/status"))
    (String.to_integer(mask, 8) &&& 0o022) == 0o022
  end

  @doc """
  Makes sure that one setup runs at a time, until this program ends in any way.
  The name exists only in memory, so nothing can be left behind.
  """
  def lock do
    {:ok, socket} = :socket.open(:local, :stream, :default)

    case :socket.bind(socket, %{family: :local, path: <<0, "omacus-setup">>}) do
      :ok -> :ok
      _ -> {:error, "Another omacus setup is running."}
    end
  end

  @doc """
  Tells the programs that this one starts from all others, also after it has ended.

  They get a secret in their environment, which only root can read. This is its hash,
  so that the record can be readable. The name of a run or the account of a program
  would not do: anyone can start `sudo`, which runs as root, with any arguments.
  """
  def mark, do: hash(secret())

  defp secret do
    with nil <- :persistent_term.get(__MODULE__, nil) do
      secret = Base.encode16(:crypto.strong_rand_bytes(32), case: :lower)
      :persistent_term.put(__MODULE__, secret)
      secret
    end
  end

  defp hash(secret), do: Base.encode16(:crypto.hash(:sha256, secret), case: :lower)

  @doc "Waits for programs that an ended run with this mark left behind."
  def settle(mark, tries \\ 100) do
    busy? =
      Enum.any?(Path.wildcard("/proc/[0-9]*/environ"), fn path ->
        with {:ok, text} <- File.read(path),
             [_, secret] <- Regex.run(~r/(?:\A|\0)#{@variable}=([0-9a-f]{64})(?:\0|\z)/, text),
             do: hash(secret) == mark,
             else: (_ -> false)
      end)

    cond do
      not busy? -> :ok
      tries == 0 -> {:error, "A program that the interrupted setup started is still running."}
      true -> Process.sleep(200) && settle(mark, tries - 1)
    end
  end

  @doc "A directory, file or link with nobody's name yet. Returns the details that identify it."
  def make!(path, "directory", {uid, gid, mode}, _) do
    allowed!()
    File.mkdir!(path)
    own!(path, uid, gid, mode)
  end

  def make!(path, "file", {uid, gid, mode}, content) do
    write_new!(path, content)
    own!(path, uid, gid, mode)
  end

  def make!(path, "link", _, to) do
    allowed!()
    File.ln_s!(to, path)
    File.lstat!(path)
  end

  defp own!(path, uid, gid, mode) do
    File.chown!(path, uid)
    File.chgrp!(path, gid)
    File.chmod!(path, mode)
    File.lstat!(path)
  end

  @doc "Writes a file that must not exist, and waits until it is on the disk."
  def write_new!(path, content) do
    allowed!()
    file = File.open!(path, [:write, :exclusive, :raw])

    with :ok <- :file.write(file, content), :ok <- :file.sync(file), :ok <- :file.close(file) do
      :ok
    else
      # Half a file would not say whose it is.
      {:error, reason} ->
        File.rm(path)
        raise "could not write #{path}: #{:file.format_error(reason)}"
    end
  end

  @doc """
  Gives something its real name. Linux refuses if anything has that name already,
  even a link to nowhere, so nothing is replaced or followed.
  """
  def name!(from, to, "directory", stat) do
    # Whether mv calls a taken name a failure depends on its version.
    {out, code} = cmd("mv", ["--no-clobber", "--no-target-directory", "--", from, to])

    case File.lstat(to) do
      {:ok, %{inode: inode}} when inode == stat.inode -> sync!(Path.dirname(to))
      {:ok, _} -> raise "something else appeared at #{to}"
      _ -> raise "mv ended with #{code}: #{String.trim(out)}"
    end
  end

  def name!(from, to, _, _) do
    allowed!()

    case File.ln(from, to) do
      :ok -> sync!(Path.dirname(to))
      {:error, :eexist} -> raise "something else appeared at #{to}"
      {:error, reason} -> raise "could not create #{to}: #{:file.format_error(reason)}"
    end
  end

  @doc "Replaces a file of Omacus with a newer one."
  def replace!(from, to) do
    allowed!()
    File.rename!(from, to)
    sync!(Path.dirname(to))
  end

  @doc """
  Removes a file, a link itself, or a directory with nothing in it. Afterwards it is gone
  from the disk too, so a record that no longer has it cannot outlive it.
  """
  def remove(path, type) do
    allowed!()

    with :ok <- if(type == "directory", do: File.rmdir(path), else: File.rm(path)),
         do: sync!(Path.dirname(path))
  end

  @doc "Waits until the names in a directory are on the disk."
  def sync!(directory) do
    {:ok, file} = :file.open(directory, [:read, :directory, :raw])
    :ok = :file.sync(file)
    :ok = :file.close(file)
  end

  @doc "Runs a system program and raises if it fails."
  def cmd!(tool, args) do
    case cmd(tool, args) do
      {out, 0} -> out
      {out, code} -> raise "#{tool} ended with #{code}: #{String.trim(out)}"
    end
  end

  # Nothing from root's environment, which could change what these do.
  def cmd(tool, args) do
    allowed!()
    none = Map.new(System.get_env(), fn {name, _} -> {name, nil} end)
    ours = %{"PATH" => Enum.join(@directories, ":"), "LC_ALL" => "C", @variable => secret()}
    env = Map.merge(none, ours)
    System.cmd(tool(tool), args, env: env, stderr_to_stdout: true)
  end

  @doc "The permission bits of file details."
  def mode(stat), do: stat.mode &&& 0o7777

  defp tool(name),
    do: @directories |> Enum.map(&Path.join(&1, name)) |> Enum.find(&File.exists?/1)

  defp allowed! do
    with {:error, text} <- allowed(), do: raise(text)
  end
end

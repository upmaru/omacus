defmodule Omacus.Key.Store do
  @moduledoc """
  Keeps the installation key in the service's private directory. This is the only code
  that uses Teals or sees the private part.

  Both parts get their place in one step, as a directory. So a directory that is not
  complete was damaged, and is never replaced.
  """
  import Bitwise
  alias Omacus.Local
  alias Omacus.Setup.Machine
  alias Teals.MLDSA65

  @name "installation-key"
  @temporary ".installation-key-"
  @private "private.der"
  @public "public"
  @sizes %{@private => 54, @public => 1_952}

  @doc """
  Returns `{:ok, public}` with the raw public part, after making a key if there is none,
  or `{:error, text}`.

  Tests pass `:at`, which is told about every point between two changes. It cannot skip
  anything.
  """
  def open(state, opts \\ []) do
    # Only a process of its own ever holds the private part, for a moment. Erlang shows
    # nobody what a sensitive process holds, not even in a crash dump.
    {pid, ref} =
      spawn_monitor(fn ->
        Process.flag(:sensitive, true)
        exit({:opened, attempt(state, Keyword.get(opts, :at, fn _ -> :ok end))})
      end)

    receive do
      {:DOWN, ^ref, :process, ^pid, {:opened, result}} -> result
      {:DOWN, ^ref, :process, ^pid, _} -> {:error, "reading it failed"}
    end
  end

  # An exception could carry the key in its text, so only its kind is told.
  defp attempt(state, at) do
    open(state, Local.own_uid(), at)
  catch
    :error, %kind{} -> {:error, "reading it failed with #{inspect(kind)}"}
    _, _ -> {:error, "reading it failed"}
  end

  # Root would leave files that the service cannot read, and has no use for a key.
  defp open(_, 0, _), do: {:error, "root must not handle it"}

  defp open(state, uid, at) do
    path = Path.join(state, @name)

    if private?(File.lstat(state), :directory, uid) and Local.parents?(state, uid) do
      with :ok <- sweep(state),
           :ok <- if(absent?(path), do: make(state, path, at), else: :ok),
           {:ok, public} <- read(path, uid),
           # A service that was killed may have named it, but not have waited for the disk.
           :ok <- sync(state),
           do: {:ok, public}
    else
      {:error, "#{state} is not a directory that only the service can use"}
    end
  end

  # These never got their real name, so nothing ever used what is in them.
  defp sweep(state) do
    with {:ok, names} <- File.ls(state) do
      for @temporary <> _ = name <- names, do: File.rm_rf(Path.join(state, name))
      :ok
    else
      {:error, reason} -> failed(state, reason)
    end
  end

  defp make(state, path, at) do
    with {:ok, key, private} <- MLDSA65.generate_key(),
         {:ok, public} <- MLDSA65.public_key(key) do
      random = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
      temporary = Path.join(state, @temporary <> random)

      with :ok <- File.mkdir(temporary),
           :ok <- File.chmod(temporary, 0o700),
           at.(:directory),
           :ok <- write(Path.join(temporary, @private), private),
           at.(:private),
           :ok <- write(Path.join(temporary, @public), public),
           at.(:public),
           :ok <- sync(temporary),
           at.(:written),
           # Linux refuses if there is a key by now, because its directory is not empty.
           :ok <- File.rename(temporary, path) do
        at.(:named)
        sync(state)
      else
        {:error, reason} ->
          File.rm_rf(temporary)
          failed(path, reason)
      end
    else
      {:error, :unavailable} -> no_library()
    end
  end

  defp write(path, content) do
    with {:ok, file} <- :file.open(path, [:write, :exclusive, :raw, :binary]) do
      result =
        with :ok <- File.chmod(path, 0o600),
             :ok <- :file.write(file, content),
             do: :file.sync(file)

      closed = :file.close(file)
      if result == :ok, do: closed, else: result
    end
  end

  # Any 32 changed bytes in the private part are a valid key too, but another one. Only
  # the stored public part can tell.
  defp read(path, uid) do
    with true <- private?(File.lstat(path), :directory, uid),
         {:ok, names} <- File.ls(path),
         true <- Enum.sort(names) == Enum.sort(Map.keys(@sizes)),
         {:ok, private} <- part(path, @private, uid),
         {:ok, public} <- part(path, @public, uid),
         {:ok, key} <- MLDSA65.load_key(private),
         {:ok, ^public} <- MLDSA65.public_key(key) do
      {:ok, public}
    else
      {:error, :unavailable} ->
        no_library()

      _ ->
        {:error,
         "#{path} is damaged, or others can read it. It was not replaced, because ExOS may trust it"}
    end
  end

  defp part(path, name, uid) do
    path = Path.join(path, name)
    size = @sizes[name]

    with {:ok, %{size: ^size}} = found <- File.lstat(path),
         true <- private?(found, :regular, uid),
         do: File.read(path),
         else: (_ -> :damaged)
  end

  defp private?({:ok, %{type: type, uid: uid, mode: mode}}, type, uid), do: (mode &&& 0o077) == 0
  defp private?(_, _, _), do: false

  defp absent?(path), do: File.lstat(path) == {:error, :enoent}

  defp sync(directory) do
    Machine.sync!(directory)
  rescue
    _ -> {:error, "#{directory} could not be written to the disk"}
  end

  defp no_library, do: {:error, "the Teals library is missing or does not load"}

  defp failed(_, text) when is_binary(text), do: {:error, text}
  defp failed(path, reason), do: {:error, "#{path}: #{:file.format_error(reason)}"}
end

defmodule Omacus.ServiceTest do
  # The parts of the service have fixed names, so these run one at a time.
  use ExUnit.Case
  import Omacus.Fixture
  import ExUnit.CaptureLog
  alias Omacus.{Config, Local}

  @moduletag :capture_log

  setup do
    %{directory: directory(), health: start_supervised!({Agent, fn -> :ok end})}
  end

  defp serve(context, opts \\ []) do
    config = %Config{
      owner_uid: Keyword.get(opts, :owner_uid, Local.own_uid()),
      target: Keyword.get(opts, :target, "exos-example-1"),
      router: %{socket: "/unused", uid: 0}
    }

    health = context.health

    defaults = [
      directory: context.directory,
      # No setup, so no key either.
      record: Path.join(context.directory, "none"),
      check: fn -> Agent.get(health, & &1) end
    ]

    children = Omacus.Application.children(config, Keyword.merge(defaults, opts))

    start_supervised!(%{
      id: :service,
      type: :supervisor,
      start: {Supervisor, :start_link, [children, Omacus.Application.options()]}
    })
  end

  defp watch(directory) do
    socket = connect(directory)
    assert %{"type" => "hello", "protocol" => 1} = next(socket)
    send!(socket, ~s({"type":"watch"}\n))
    socket
  end

  defp until(socket, health) do
    case next(socket) do
      %{"health" => ^health} = status -> status
      %{"type" => "status"} -> until(socket, health)
    end
  end

  test "greets the owner and sends the target and health", context do
    serve(context)
    socket = watch(context.directory)
    assert until(socket, "ready")["target"] == "exos-example-1"
  end

  # The other conversations are about what a client does.
  for {file, uid_offset} <- [{"status", 0}, {"bad-request", 0}, {"refused", 1}] do
    test "answers like the #{file} sample", context do
      Agent.update(context.health, fn _ -> :starting end)

      serve(context,
        owner_uid: Local.own_uid() + unquote(uid_offset),
        check: fn -> settled(context.health) end,
        interval: 10,
        repeat: 50
      )

      socket = connect(context.directory)

      for step <- File.stream!("contracts/owner/v1/#{unquote(file)}.jsonl"),
          do: replay(JSON.decode!(step), socket, context.health)
    end
  end

  # The first check does not end while the sample still says starting.
  defp settled(health) do
    with :starting <- Agent.get(health, & &1) do
      Process.sleep(5)
      settled(health)
    end
  end

  defp replay(%{"from" => "client", "message" => message}, socket, _),
    do: send!(socket, JSON.encode!(message) <> "\n")

  defp replay(%{"message" => %{"type" => "status", "health" => value} = message}, socket, health) do
    result = %{"starting" => :starting, "ready" => :ok, "failed" => {:error, :missing}}[value]
    Agent.update(health, fn _ -> result end)
    assert until(socket, value) == message
  end

  defp replay(%{"message" => %{"type" => "hello"} = message}, socket, _),
    do:
      assert(
        Map.delete(next(socket), "service_version") == Map.delete(message, "service_version")
      )

  defp replay(%{"message" => message}, socket, _), do: assert(next(socket) == message)
  defp replay(%{"closes" => "service"}, socket, _), do: assert(next(socket) == :closed)
  defp replay(_, _, _), do: :ok

  test "publishes a finished socket in place of leftovers", context do
    path = Path.join(context.directory, "owner.sock")
    for old <- [path, path <> ".new"], do: :socket.close(listen(old))
    serve(context)
    assert Bitwise.band(File.lstat!(path).mode, 0o777) == 0o666
    assert Local.socket?(path, Local.own_uid())
    refute File.exists?(path <> ".new")
    assert %{"type" => "hello"} = next(connect(context.directory))
  end

  test "every moment the socket is visible, it accepts connections", context do
    path = Path.join(context.directory, "owner.sock")

    watcher =
      Task.async(fn ->
        fn -> Local.connect(path, 1_000) end
        |> Stream.repeatedly()
        |> Enum.find(&(&1 != {:error, :enoent}))
      end)

    serve(context)
    assert {:ok, _} = Task.await(watcher)
  end

  test "removes the socket when it stops and comes back as a new one", context do
    path = Path.join(context.directory, "owner.sock")
    serve(context)
    socket = watch(context.directory)
    assert %{"type" => "status"} = next(socket)
    stop_supervised!(:service)
    refute File.exists?(path)
    assert :closed = Enum.find(Stream.repeatedly(fn -> next(socket) end), &(&1 == :closed))

    serve(context, target: "exos-example-2")
    assert Local.socket?(path, Local.own_uid())
    Process.delete(:buffer)
    assert next_status(watch(context.directory))["target"] == "exos-example-2"
  end

  defp next_status(socket),
    do: Enum.find(Stream.repeatedly(fn -> next(socket) end), & &1["target"])

  test "without a target there is no socket", context do
    assert Omacus.Application.children(%Config{owner_uid: 1}) == []
    log = capture_log(fn -> Omacus.Application.children(%Config{owner_uid: 1}) end)
    assert log =~ "No target is selected"
    assert File.ls!(context.directory) == []
  end

  test "does not publish in a directory others can change", context do
    File.chmod!(context.directory, 0o777)

    assert_raise RuntimeError, ~r/must be a directory that only the service/, fn ->
      serve(context)
    end

    assert File.ls!(context.directory) == []
  end

  test "another account gets only the refusal", context do
    serve(context, owner_uid: Local.own_uid() + 1)
    socket = connect(context.directory)
    assert next(socket) == %{"type" => "error", "code" => "refused"}
    assert next(socket) == :closed
  end

  test "any other input is a bad request", context do
    serve(context)

    for input <- [
          ~s({"type":"pair","name":"example"}\n),
          "hello\n",
          "[]\n",
          <<255, 10>>,
          ~s({"type":"watch"}\n{"type":"watch"}\n),
          String.duplicate("a", 5_000)
        ] do
      Process.delete(:buffer)
      socket = connect(context.directory)
      assert %{"type" => "hello"} = next(socket)
      send!(socket, input)
      assert next(socket) == %{"type" => "error", "code" => "bad_request"}
      assert next(socket) == :closed
    end
  end

  test "input after watch is a bad request too", context do
    serve(context)
    socket = watch(context.directory)
    assert until(socket, "ready")
    send!(socket, "x")
    assert next(socket) == %{"type" => "error", "code" => "bad_request"}
    assert next(socket) == :closed
  end

  test "a request may arrive in pieces", context do
    serve(context)
    socket = connect(context.directory)
    assert %{"type" => "hello"} = next(socket)
    send!(socket, ~s({"type":))
    Process.sleep(20)
    send!(socket, ~s("watch","example":true}\n))
    assert %{"type" => "status"} = next(socket)
  end

  test "closes a client that never asks, and keeps one that stays quiet after watch", context do
    serve(context, request_timeout: 100, repeat: 50)
    silent = connect(context.directory)
    assert %{"type" => "hello"} = next(silent)
    assert next(silent) == :closed

    socket = watch(context.directory)
    until(socket, "ready")
    # Several times the request limit, with a repeated status each 50 ms.
    for _ <- 1..8, do: assert(%{"health" => "ready"} = next(socket, 500))
  end

  test "sends each change to every watcher", context do
    serve(context, interval: 20)
    sockets = for _ <- 1..2, do: watch(context.directory)

    for {result, health} <- [
          {{:error, :missing}, "failed"},
          {:ok, "ready"},
          {{:error, :wrong_peer}, "failed"}
        ] do
      Agent.update(context.health, fn _ -> result end)

      for socket <- sockets do
        Process.delete(:buffer)
        assert until(socket, health)["target"] == "exos-example-1"
      end
    end
  end

  test "serves 16 connections and takes another when one leaves", context do
    serve(context)
    [first | _] = sockets = for _ <- 1..16, do: watch(context.directory)

    for socket <- sockets do
      assert %{"type" => "status"} = next(socket)
    end

    assert next(connect(context.directory)) == :closed
    :socket.close(first)
    Process.sleep(50)
    assert %{"type" => "hello"} = next(connect(context.directory))
  end

  test "drops a client that stops reading, without delaying others", context do
    serve(context, repeat: 1, stall_timeout: 200)
    stalled = watch(context.directory)
    good = watch(context.directory)
    assert Task.Supervisor.children(Omacus.Owner.Connections) |> length() == 2

    # The other client keeps getting statuses while this one is stuck.
    for _ <- 1..300, do: assert(%{"type" => "status"} = next(good))
    Process.sleep(200)
    for _ <- 1..50, do: assert(%{"type" => "status"} = next(good))
    assert Task.Supervisor.children(Omacus.Owner.Connections) |> length() == 1
    :socket.close(stalled)
  end

  test "a slow reader gets the latest status, not a backlog", context do
    serve(context, interval: 1, repeat: 60_000)
    socket = watch(context.directory)
    until(socket, "ready")

    for n <- 1..400 do
      result = if rem(n, 2) == 0, do: :ok, else: {:error, :missing}
      Agent.update(context.health, fn _ -> result end)
      Process.sleep(2)
    end

    Agent.update(context.health, fn _ -> {:error, :missing} end)
    Process.sleep(50)

    received =
      fn -> next(socket, 100) end |> Stream.repeatedly() |> Enum.take_while(&(&1 != :silent))

    assert List.last(received)["health"] == "failed"
    # Linux itself holds a few messages. The service adds at most one.
    assert length(received) < 40
  end
end

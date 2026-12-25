defmodule Omacus.HealthTest do
  use ExUnit.Case
  import Omacus.Fixture
  alias Omacus.{Health, Local, Router}

  @moduletag :capture_log

  defp router(context, opts) do
    path = Path.join(context.directory, "router.sock")
    uid = Keyword.get(opts, :uid, Local.own_uid())
    start_supervised!({Health, [check: fn -> Router.check(path, uid) end, interval: 20]})
    path
  end

  setup do
    %{directory: directory()}
  end

  test "follows the router as it appears, disappears and returns", context do
    path = router(context, [])
    if Health.watch() == "starting", do: assert_receive({:health, "failed"})
    listener = listen(path)
    assert_receive {:health, "ready"}
    :socket.close(listener)
    # The file is still there, but nothing listens.
    assert_receive {:health, "failed"}
    File.rm!(path)
    listener = listen(path)
    assert_receive {:health, "ready"}
    File.rm!(path)
    assert_receive {:health, "failed"}
    :socket.close(listener)
  end

  test "says starting until the first check ends, and counts a hang as failed" do
    start_supervised!({Health, [check: fn -> Process.sleep(:infinity) end, limit: 100]})
    assert Health.watch() == "starting"
    refute_receive {:health, _}, 50
    assert_receive {:health, "failed"}
  end

  test "a check that crashes counts as failed and is tried again" do
    count = :counters.new(1, [])

    check = fn ->
      :counters.add(count, 1, 1)
      if :counters.get(count, 1) == 1, do: raise("example"), else: :ok
    end

    start_supervised!({Health, [check: check, interval: 100]})
    if Health.watch() == "starting", do: assert_receive({:health, "failed"})
    assert_receive {:health, "ready"}, 500
  end

  test "tells what is wrong with the router", %{directory: directory} do
    path = Path.join(directory, "router.sock")
    uid = Local.own_uid()
    assert Router.check(path, uid) == {:error, :missing}
    listener = listen(path)
    assert Router.check(path, uid) == :ok

    # The socket or its directory belongs to someone else.
    assert Router.check(path, uid + 1) == {:error, :unsafe_path}
    File.chmod!(directory, 0o777)
    assert Router.check(path, uid) == {:error, :unsafe_path}
    File.chmod!(directory, 0o755)

    link = Path.join(directory, "link.sock")
    File.ln_s!(path, link)
    assert Router.check(link, uid) == {:error, :unsafe_path}

    :socket.close(listener)
    assert Router.check(path, uid) == {:error, :no_answer}
    File.rm!(path)
    File.write!(path, "")
    assert Router.check(path, uid) == {:error, :unsafe_path}
  end
end

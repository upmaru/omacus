defmodule Omacus.CLITest do
  use ExUnit.Case, async: true
  import Omacus.Fixture
  alias Omacus.{CLI, Local}

  @hello ~s({"type":"hello","protocol":1,"service_version":"0.1.0","capabilities":["status"]}\n)
  @status ~s({"type":"status","target":"exos-example-1","health":"ready"}\n)

  setup do
    %{directory: directory()}
  end

  # The fixture service runs as this user, which a real client would refuse.
  defp status(directory, opts \\ []) do
    defaults = [directory: directory, service: {:ok, Local.own_uid()}, own_uid: -1, timeout: 300]
    CLI.run(["status", "--json"], Keyword.merge(defaults, opts))
  end

  defp failure({code, out, _}), do: {code, JSON.decode!(out)["error"]}

  test "shows the target and health", %{directory: directory} do
    service(directory, @hello <> @status)
    assert {0, out, ""} = status(directory)
    assert JSON.decode!(out) == %{"target" => "exos-example-1", "health" => "ready"}
  end

  test "is readable without --json", %{directory: directory} do
    opts = [directory: directory, service: {:ok, Local.own_uid()}, own_uid: -1]
    service(directory, @hello <> @status)
    assert {0, "Target  exos-example-1\nHealth  ready: " <> _, ""} = CLI.run(["status"], opts)
    assert {3, "", "Omacus is not set up" <> _} = CLI.run(["status"], service: :error)
  end

  test "tells every condition apart", %{directory: directory} do
    assert failure(status(directory, service: :error)) == {3, "not_set_up"}
    assert failure(status(directory)) == {4, "not_running"}
    assert failure(status(Path.join(directory, "none"))) == {4, "not_running"}

    for {text, expected} <- [
          {~s({"type":"error","code":"refused"}\n), {6, "refused"}},
          {~s({"type":"hello","protocol":2}\n), {7, "unsupported"}},
          {"hello\n", {8, "unreadable"}},
          {String.duplicate("a", 5_000), {8, "unreadable"}},
          {@hello <> @hello, {8, "unreadable"}},
          {@hello <> ~s({"type":"error","code":"bad_request"}\n), {8, "unreadable"}},
          {@hello, {9, "lost"}},
          {"", {9, "lost"}}
        ] do
      service(directory, text)
      assert failure(status(directory)) == expected
      File.rm!(Path.join(directory, "owner.sock"))
    end
  end

  test "gives up on a frozen service", %{directory: directory} do
    service(directory, @hello, :hold)
    assert failure(status(directory)) == {9, "lost"}
  end

  test "reports a socket nobody listens on as not running", %{directory: directory} do
    :socket.close(listen(Path.join(directory, "owner.sock")))
    assert failure(status(directory)) == {4, "not_running"}
  end

  test "reads nothing from an unverified service", %{directory: directory} do
    path = Path.join(directory, "owner.sock")
    unverified = {5, "unverified"}
    service(directory, @hello <> @status)

    # The account does not match, or is this user, or anyone can replace the socket.
    assert failure(status(directory, service: {:ok, Local.own_uid() + 1})) == unverified
    File.chmod!(directory, 0o777)
    assert failure(status(directory)) == unverified
    File.chmod!(directory, 0o755)
    assert failure(status(directory, own_uid: Local.own_uid())) == unverified

    File.rm!(path)
    File.write!(path, "")
    assert failure(status(directory)) == unverified
    File.rm!(path)
    :socket.close(listen(path <> ".real"))
    File.ln_s!(path <> ".real", path)
    assert failure(status(directory)) == unverified
  end

  test "explains its use" do
    assert {0, "Usage: omacus status" <> _, ""} = CLI.run(["--help"])
    assert {2, "", "Usage: omacus status" <> _} = CLI.run(["pair"])
    assert {2, "", _} = CLI.run([])
  end
end

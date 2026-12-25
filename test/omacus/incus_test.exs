defmodule Omacus.IncusTest do
  use ExUnit.Case, async: true
  import Omacus.InventedHost
  alias Omacus.{Fixture, Local}
  alias Omacus.Setup.{Host, Incus, Plan}

  # None of these may reach an Incus on this computer, so each names its own socket.
  defp invented(answers) do
    path = Path.join(Fixture.directory(), "incus.sock")
    listener = Fixture.listen(path)
    parent = self()

    pid =
      spawn_link(fn ->
        for answer <- answers do
          {:ok, socket} = :socket.accept(listener)
          {:ok, request} = :socket.recv(socket, 0, 1_000)
          send(parent, {:request, request})
          if answer == :silent, do: Process.sleep(:infinity)
          :socket.send(socket, answer)
          :socket.close(socket)
        end
      end)

    :ok = :socket.setopt(listener, {:otp, :controlling_process}, pid)
    path
  end

  defp ok(urls), do: reply("200 OK", JSON.encode!(%{type: "sync", metadata: urls}))

  defp reply(status, body),
    do: "HTTP/1.0 #{status}\r\nContent-Type: application/json\r\n\r\n#{body}"

  defp projects(path, timeout \\ 5_000), do: Incus.projects(path, Local.own_uid(), timeout)

  test "asks once, only reads, and names every project" do
    path = invented([ok(~w(/1.0/projects/one%20more /1.0/projects/default))])
    assert projects(path) == {:ok, ["default", "one more"]}
    assert_received {:request, "GET /1.0/projects HTTP/1.0\r\nHost: incus\r\n\r\n"}
    refute_received {:request, _}
  end

  test "waits while Incus starts, but not forever" do
    starting = reply("503 Service Unavailable", ~s({"error":"Daemon is starting up"}))
    path = invented([starting, starting, ok(["/1.0/projects/default"])])
    assert projects(path) == {:ok, ["default"]}

    path = invented(List.duplicate(starting, 3))
    assert projects(path, 700) == {:error, "it did not finish starting"}
    assert projects(invented([:silent]), 200) == {:error, "it did not answer"}
  end

  test "says what is wrong with any other answer" do
    unreadable = {:error, "its answer could not be read"}
    assert projects(invented([""])) == {:error, "it did not answer"}

    assert projects(invented([reply("403 Forbidden", "{}")])) ==
             {:error, "it answered with status 403"}

    for answer <- [
          "hello",
          reply("200 OK", "not JSON"),
          reply("200 OK", "{}"),
          ok([]),
          ok(nil),
          ok([1]),
          ok(["/1.0/instances/one"]),
          ok(["/1.0/projects/"]),
          ok(["/1.0/projects/one/two"]),
          ok(["/1.0/projects/%"]),
          # A line break, an escape sequence, broken UTF-8 and text that runs backwards.
          ok(["/1.0/projects/a%0Ab"]),
          ok(["/1.0/projects/a%1B[2J"]),
          ok(["/1.0/projects/a%FF"]),
          ok(["/1.0/projects/a%E2%80%AEb"]),
          ok(["/1.0/projects/default", "/1.0/projects/#{String.duplicate("a", 1_100_000)}"])
        ],
        do: assert(projects(invented([answer])) == unreadable, inspect(answer, limit: 5))
  end

  test "sends nothing to a socket that is not root's own" do
    unsafe = fn path -> {:error, "#{path} is missing or not safe to use"} end
    path = Path.join(Fixture.directory(), "incus.sock")
    assert projects(path) == unsafe.(path)
    path = invented([ok(["/1.0/projects/default"])])
    assert Incus.projects(path, Local.own_uid() + 1, 500) == unsafe.(path)
    File.chmod!(Path.dirname(path), 0o777)
    assert projects(path) == unsafe.(path)
    refute_received {:request, _}
  end

  test "a plan shows the answer, and its ID covers it" do
    input = %{
      target: "exos-example-1",
      domain: "example.internal",
      owner: "example",
      router: Host.router()
    }

    observe = fn router, paths -> {Map.put(host(), :router, router), details(paths)} end
    {:ok, plan} = Plan.make(input, observe: observe)
    assert plan.incus == %{asked: false}
    assert Enum.any?(plan.limits, &(&1 =~ "Incus projects without instances"))

    named = Plan.with_projects(plan, {:ok, ["default"]})
    assert named.incus == %{asked: true, projects: ["default"]}
    refute Enum.any?(named.limits, &(&1 =~ "Incus projects without instances"))

    failed = Plan.with_projects(plan, {:error, "it did not answer"})
    assert Enum.any?(failed.limits, &(&1 =~ "because asking Incus failed"))

    others = [plan, failed, Plan.with_projects(plan, {:ok, ["default", "example"]})]
    assert [named | others] |> Enum.uniq_by(& &1.id) |> length() == 4
    assert named == Plan.with_projects(plan, {:ok, ["default"]})

    # A saved plan cannot claim an answer.
    for plan <- [named, failed, %{plan | incus: named.incus}, Map.delete(plan, :incus)],
        do:
          assert(
            {:stale, ["the plan was edited" <> _]} =
              plan |> JSON.encode!() |> JSON.decode!() |> Plan.again(observe: observe)
          )
  end
end

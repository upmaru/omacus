defmodule Omacus.ApplyTest do
  use ExUnit.Case, async: true
  import Omacus.InventedHost
  alias Omacus.{CLI, Fixture}
  alias Omacus.Setup.{Apply, Machine, Record}

  # Setup itself is tested by test/apply.sh, on computers that do not exist. Here it
  # must refuse everything, since these tests run on a real one.
  test "changes nothing unless it is the installed package" do
    assert {:error, _} = Machine.allowed()

    path = Path.join(Fixture.directory(), "file")
    stat = File.stat!("/")

    for change <- [
          fn -> Machine.make!(path, "directory", {0, 0, 0o755}, nil) end,
          fn -> Machine.make!(path, "file", {0, 0, 0o644}, "text") end,
          fn -> Machine.make!(path, "link", nil, "/") end,
          fn -> Machine.write_new!(path, "text") end,
          fn -> Machine.name!(path <> "1", path, "file", stat) end,
          fn -> Machine.name!(path <> "1", path, "directory", stat) end,
          fn -> Machine.replace!(path <> "1", path) end,
          fn -> Machine.remove(path, "file") end,
          fn -> Machine.cmd("mv", ["--version"]) end,
          fn -> Machine.cmd!("mv", ["--version"]) end,
          fn -> Record.create!(Record.new("plan")) end,
          fn -> Record.save!(Record.new("plan")) end
        ],
        do: assert_raise(RuntimeError, change)

    assert File.lstat(path) == {:error, :enoent}
  end

  test "the commands stop before they read a plan or ask" do
    ask = fn _ -> flunk("must not ask") end

    for command <- [["apply", "/nowhere.json"], ["undo"]] do
      assert {17, "", text} = CLI.run(["setup" | command], ask: ask)
      assert text =~ "Nothing was changed."
    end

    assert {2, "", _} = CLI.run(["setup", "apply"])
    assert {2, "", _} = CLI.run(["setup", "apply", "--help"])
    assert {2, "", _} = CLI.run(["setup", "undo", "now"])
  end

  test "a plan cannot be applied from here, whoever calls the code" do
    input = %{
      target: "exos-example-1",
      domain: "example.internal",
      owner: "example",
      router: Omacus.Setup.Host.router()
    }

    observe = fn router, paths -> {Map.put(host(), :router, router), details(paths)} end
    {:ok, plan} = Omacus.Setup.Plan.make(input, observe: observe)
    assert {:error, "the omacus package is not installed" <> _, _} = Apply.run(plan)

    observe = fn router, paths ->
      {Map.merge(host(), %{router: router, packages: {:ok, ~w(incus-7.7.0-1 omacus-0.1.0_dev-1)}}),
       Map.put(details(paths), "/usr/lib/omacus", {:ok, directory()})}
    end

    {:ok, plan} = Omacus.Setup.Plan.make(input, observe: observe)
    {:error, not_allowed} = Machine.allowed()
    assert {:error, ^not_allowed, _} = Apply.run(plan, observe: observe)
  end

  test "a record keeps its entries in the order they were made" do
    record = Record.new("plan")
    names = fn record -> Enum.map(record["entries"], & &1["name"]) end

    record =
      Enum.reduce(~w(a b c), record, &Record.put(&2, %{"kind" => "file", "name" => &1}))

    changed = Record.put(record, %{"kind" => "file", "name" => "b", "inode" => 1})
    assert names.(changed) == ~w(a b c)
    assert Record.entry(changed, "b")["inode"] == 1
    assert names.(Record.delete(changed, "a")) == ~w(b c)
    assert Record.new("plan")["run"] != record["run"]
  end
end

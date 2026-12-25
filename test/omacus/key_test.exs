defmodule Omacus.KeyTest do
  # The part of the service has a fixed name, so these run one at a time.
  use ExUnit.Case
  import ExUnit.CaptureLog
  alias Omacus.{CLI, Fixture, Key, Local}
  alias Omacus.Key.{Export, Store}
  alias Teals.MLDSA65

  # Every key here is made by the test. No assertion may compare the private part itself,
  # because a failure would print it.
  setup do
    directory = Fixture.directory()
    state = Path.join(directory, "state")
    run = Path.join(directory, "run")
    for path <- [state, run], do: File.mkdir!(path)
    File.chmod!(state, 0o700)
    File.chmod!(run, 0o755)
    %{state: state, run: run, key: Path.join(state, "installation-key"), directory: directory}
  end

  defp hash(path), do: :crypto.hash(:sha256, File.read!(path))

  # What is there, without the content itself.
  defp tree(path) do
    for path <- [path | Path.wildcard(path <> "/**", match_dot: true)] do
      stat = File.lstat!(path)
      {path, stat.type, stat.mode, stat.inode, if(stat.type == :regular, do: hash(path))}
    end
  end

  describe "the store" do
    test "makes one key and keeps it", %{state: state, key: key} do
      assert {:ok, public} = Store.open(state)
      before = tree(state)
      assert {:ok, ^public} = Store.open(state)
      assert tree(state) == before

      assert File.ls!(state) == ["installation-key"]
      assert Enum.sort(File.ls!(key)) == ["private.der", "public"]
      assert Bitwise.band(File.stat!(key).mode, 0o777) == 0o700

      for name <- File.ls!(key),
          do: assert(Bitwise.band(File.stat!(Path.join(key, name)).mode, 0o777) == 0o600)

      # The private part is what Teals reads, and belongs to the public one.
      {:ok, signer} = MLDSA65.load_key(File.read!(Path.join(key, "private.der")))
      {:ok, signature} = MLDSA65.sign(signer, "text")
      assert MLDSA65.verify(public, "text", signature) == :ok
    end

    test "gives every installation another key", %{state: state, run: run} do
      File.chmod!(run, 0o700)
      {:ok, one} = Store.open(state)
      {:ok, other} = Store.open(run)
      assert one != other
      assert Export.key_id(one) != Export.key_id(other)
    end

    test "has a whole key or none at every point", %{state: state, key: key} do
      points = [:directory, :private, :public, :written, :named]
      parent = self()
      {:ok, _} = Store.open(state, at: &send(parent, {:point, &1}))
      for point <- points, do: assert_received({:point, ^point})
      refute_received {:point, _}

      for point <- points do
        File.rm_rf!(key)
        stop = fn at -> if at == point, do: raise("stopped") end
        assert {:error, "reading it failed with RuntimeError"} = Store.open(state, at: stop)
        assert File.exists?(key) == (point == :named)
        left = if point == :named, do: hash(Path.join(key, "public"))

        assert {:ok, public} = Store.open(state)
        assert left in [nil, :crypto.hash(:sha256, public)]
        assert File.ls!(state) == ["installation-key"]
      end
    end

    test "does not tell what an exception says", %{state: state} do
      for stop <- [
            fn _ -> raise "secret" end,
            fn _ -> throw("secret") end,
            fn _ -> exit("secret") end
          ] do
        log =
          capture_log(fn ->
            assert {:error, text} = Store.open(state, at: stop)
            refute text =~ "secret"
          end)

        refute log =~ "secret"
      end
    end

    test "never replaces a key that is damaged", %{state: state, key: key} do
      private = Path.join(key, "private.der")
      public = Path.join(key, "public")
      # The last byte is part of the key, so Teals still loads what comes out.
      change = fn path ->
        bytes = File.read!(path)
        start = binary_part(bytes, 0, byte_size(bytes) - 1)
        File.write!(path, [start, Bitwise.bxor(:binary.last(bytes), 1)])
      end

      for {name, damage} <- [
            only_public: fn -> File.rm!(private) end,
            only_private: fn -> File.rm!(public) end,
            empty: fn -> for path <- [private, public], do: File.rm!(path) end,
            other_private: fn -> change.(private) end,
            other_public: fn -> change.(public) end,
            short_private: fn -> File.write!(private, "") end,
            long_public: fn -> File.write!(public, "a", [:append]) end,
            another_file: fn -> File.write!(Path.join(key, "other"), "") end,
            readable_private: fn -> File.chmod!(private, 0o640) end,
            readable_directory: fn -> File.chmod!(key, 0o755) end,
            link: fn ->
              File.rename!(private, Path.join(state, "elsewhere"))
              File.ln_s!("../elsewhere", private)
            end,
            linked_directory: fn ->
              File.rename!(key, Path.join(state, "elsewhere"))
              File.ln_s!("elsewhere", key)
            end,
            file: fn ->
              File.rm_rf!(key)
              File.write!(key, "")
            end
          ] do
        {:ok, _} = Store.open(state)
        damage.()
        before = tree(state)
        assert {name, {:error, text}} = {name, Store.open(state)}
        assert {name, text =~ "It was not replaced"} == {name, true}
        assert {name, tree(state) == before} == {name, true}
        for path <- File.ls!(state), do: File.rm_rf!(Path.join(state, path))
      end
    end

    test "needs a directory that only the service can use", %{state: state, directory: directory} do
      refused = "is not a directory that only the service can use"

      for change <- [
            fn -> File.chmod!(state, 0o750) end,
            fn -> File.chmod!(state, 0o701) end,
            fn -> File.chmod!(state, 0o700) && File.chmod!(directory, 0o777) end
          ] do
        change.()
        assert {:error, text} = Store.open(state)
        assert text =~ refused
        assert File.ls!(state) == []
      end

      File.chmod!(directory, 0o755)
      File.ln_s!("state", Path.join(directory, "link"))

      for name <- ["link", "none"],
          do: assert({:error, _} = Store.open(Path.join(directory, name)))

      assert File.ls!(state) == []
    end

    test "two services at once agree on one key", %{state: state, key: key} do
      for _ <- 1..20 do
        File.rm_rf!(key)

        results =
          1..2
          |> Enum.map(fn _ -> Task.async(fn -> Store.open(state) end) end)
          |> Task.await_many()

        # The one that is later may find the name taken, or have lost its temporary directory
        # to the other's cleaning. Both cannot fail.
        assert Enum.any?(results, &match?({:ok, _}, &1)), inspect(results)
        assert {:ok, public} = Store.open(state)

        for result <- results do
          case result do
            {:ok, other} ->
              assert other == public

            {:error, text} ->
              assert text =~
                       ~r"/installation-key: (file already exists|no such file or directory)\z" or
                       text =~
                         ~r"/\.installation-key-[0-9a-f]{16} could not be written to the disk\z"
          end
        end
      end
    end

    # It refuses root, so no command that root runs can load the library.
    test "is the only code that uses Teals" do
      {:ok, modules} = :application.get_key(:omacus, :modules)
      assert Store in modules

      for module <- modules, module != Store do
        {:ok, {_, [imports: imports, atoms: atoms]}} =
          module |> :code.which() |> :beam_lib.chunks([:imports, :atoms])

        names = Enum.map(imports, &elem(&1, 0)) ++ Enum.map(atoms, &elem(&1, 1))

        assert {module, Enum.filter(names, &String.starts_with?("#{&1}", "Elixir.Teals"))} ==
                 {module, []}
      end
    end
  end

  describe "the service" do
    defp record(directory, state) do
      path = Path.join(directory, "record.json")
      record = Map.put(Omacus.Setup.Record.new("plan"), "state", state)
      File.write!(path, JSON.encode!(record))
      File.chmod!(path, 0o644)
      path
    end

    defp serve(context, opts \\ []) do
      defaults = [
        target: "exos-example-1",
        domain: "example.internal",
        directory: context.run,
        state: context.state,
        record: Path.join(context.directory, "record.json"),
        writer: Local.own_uid(),
        again: 10
      ]

      pid = start_supervised!({Key, Keyword.merge(defaults, opts)})
      # Once it answers, it has looked at least once.
      :sys.get_state(pid)
      pid
    end

    defp published(context), do: File.exists?(Export.path(context.run))

    defp wait(fun, tries \\ 200) do
      cond do
        fun.() -> :ok
        tries == 0 -> flunk("waited in vain")
        true -> Process.sleep(10) && wait(fun, tries - 1)
      end
    end

    @tag :capture_log
    test "makes the key only once setup has finished", context do
      File.write!(Export.path(context.run), "from an earlier service")
      serve(context)
      refute published(context)
      record(context.directory, "unfinished")
      Process.sleep(50)
      assert File.ls!(context.state) == []
      refute published(context)

      record(context.directory, "complete")
      wait(fn -> published(context) end)
      {:ok, public} = Store.open(context.state)
      assert {:ok, document} = context.run |> Export.path() |> File.read!() |> Export.parse()
      assert document == Export.document("exos-example-1", "example.internal", public)
      assert Bitwise.band(File.stat!(Export.path(context.run)).mode, 0o777) == 0o644

      stop_supervised!(Key)
      refute published(context)
    end

    @tag :capture_log
    test "believes only a record that nobody else can change", context do
      path = record(context.directory, "complete")

      for {name, change, back} <- [
            {:mode, fn -> File.chmod!(path, 0o664) end, fn -> File.chmod!(path, 0o644) end},
            {:parent, fn -> File.chmod!(context.directory, 0o777) end,
             fn -> File.chmod!(context.directory, 0o755) end},
            {:link,
             fn ->
               File.rename!(path, path <> ".real")
               File.ln_s!(path <> ".real", path)
             end, fn -> File.rename!(path <> ".real", path) end}
          ] do
        change.()
        serve(context, again: 60_000)
        assert {name, File.ls!(context.state)} == {name, []}
        stop_supervised!(Key)
        back.()
      end

      # The default is root, and the record is this account's.
      serve(context, writer: 0, again: 60_000)
      assert File.ls!(context.state) == []
    end

    test "says why there is no key and goes on", context do
      record(context.directory, "complete")
      File.mkdir!(context.key)

      log =
        capture_log(fn ->
          pid = serve(context)
          assert Process.alive?(pid)
        end)

      assert log =~ "There is no installation key to use: #{context.key} is damaged"
      refute published(context)
      assert File.ls!(context.key) == []
    end

    test "publishes nothing without a domain", context do
      record(context.directory, "complete")
      assert capture_log(fn -> serve(context, domain: nil) end) =~ "no routing domain"
      refute published(context)
    end
  end

  describe "omacus key" do
    setup context do
      {:ok, public} = Store.open(context.state)
      document = Export.document("exos-example-1", "example.internal", public)
      :ok = Export.write(Export.path(context.run), document)
      %{document: document, path: Export.path(context.run)}
    end

    defp key(context, args \\ ["--json"], opts \\ []) do
      defaults = [directory: context.run, service: {:ok, Local.own_uid()}]
      CLI.run(["key" | args], Keyword.merge(defaults, opts))
    end

    defp failure({code, out, _}), do: {code, JSON.decode!(out)["error"]}

    test "shows what ExOS needs", context do
      assert {0, out, ""} = key(context)
      assert JSON.decode!(out) == context.document
      %{"gateways" => [%{"id" => "omacus", "keys" => [entry]} = gateway]} = context.document
      assert "k-" <> <<_::binary-16>> = entry["key_id"]
      assert byte_size(entry["public_key"]) == 2_603

      assert {0, text, ""} = key(context, [])
      assert text =~ "\n#{JSON.encode!(gateway)}\n"
      for name <- ["exos-example-1", "example.internal"], do: assert(text =~ name)
      assert text =~ "Replacing all of it would end the trust in every other\ngateway."
    end

    test "tells every condition apart", context do
      unverified = {5, "unverified"}
      own = Local.own_uid()
      assert failure(key(context, ["--json"], service: :error)) == {3, "not_set_up"}

      assert failure(key(context, ["--json"], directory: context.run <> "/no")) ==
               {4, "not_running"}

      assert failure(key(context, ["--json"], service: {:ok, own + 1})) == unverified
      assert failure(key(context, ["--json"], service: {:ok, 0})) == unverified

      File.chmod!(context.path, 0o664)
      assert failure(key(context)) == unverified
      File.chmod!(context.path, 0o644)
      File.chmod!(context.run, 0o777)
      assert failure(key(context)) == unverified
      File.chmod!(context.run, 0o755)
      assert {0, _, ""} = key(context)

      File.rename!(context.path, context.path <> ".real")
      File.ln_s!(context.path <> ".real", context.path)
      assert failure(key(context)) == unverified
      File.rm!(context.path)
      assert failure(key(context)) == {18, "no_key"}
      assert {18, "", "The Omacus service has no installation key" <> _} = key(context, [])
      assert {2, "", "Usage" <> _} = key(context, ["now"])
    end

    test "prints nothing that ExOS would refuse", context do
      good = context.document
      [%{"keys" => [entry]} = gateway] = good["gateways"]
      with_key = fn key -> %{good | "gateways" => [%{gateway | "keys" => [key]}]} end
      # The last character has two bits that count for nothing, so this is the same key.
      <<start::binary-2602, last>> = entry["public_key"]
      same = start <> <<last + 1>>

      for {name, bad} <- [
            version: %{good | "version" => 2},
            host: %{good | "host_id" => "exos example"},
            host_text: %{good | "host_id" => "\e[2J", "targets" => ["\e[2J"]},
            domain: %{good | "domain" => "Example.internal"},
            no_targets: %{good | "targets" => []},
            other_target: %{good | "targets" => ["exos-example-2"]},
            no_gateway: %{good | "gateways" => []},
            two_gateways: %{good | "gateways" => [gateway, gateway]},
            gateway: %{good | "gateways" => [%{gateway | "id" => "other"}]},
            more: Map.put(good, "extra", "text"),
            more_in_key: with_key.(Map.put(entry, "not_after", 1)),
            key_id: with_key.(%{entry | "key_id" => "k1"}),
            short: with_key.(%{entry | "public_key" => start}),
            padded: with_key.(%{entry | "public_key" => entry["public_key"] <> "="}),
            other_spelling: with_key.(%{entry | "public_key" => same}),
            not_text: with_key.(%{entry | "public_key" => 1}),
            list: [good]
          ] do
        File.write!(context.path, JSON.encode!(bad))
        assert {name, failure(key(context))} == {name, {8, "unreadable"}}
        assert {name, elem(key(context, []), 1)} == {name, ""}
      end

      for text <- ["", "{", JSON.encode!(good) <> String.duplicate(" ", 8_192)] do
        File.write!(context.path, text)
        assert failure(key(context)) == {8, "unreadable"}
      end
    end
  end
end

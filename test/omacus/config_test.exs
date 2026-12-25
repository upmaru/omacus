defmodule Omacus.ConfigTest do
  use ExUnit.Case, async: true
  alias Omacus.{Config, Fixture, Local}

  @good %{
    version: 1,
    owner_uid: 1000,
    target: "exos-example-1",
    router: %{socket: "/run/example/router.sock", uid: 950}
  }

  setup do
    %{path: Path.join(Fixture.directory(), "service.json")}
  end

  defp load(path, doc, own \\ 960) do
    File.write!(path, if(is_binary(doc), do: doc, else: JSON.encode!(doc)))
    File.chmod!(path, 0o644)
    Config.load(path, own, Local.own_uid())
  end

  test "reads the recorded choices", %{path: path} do
    assert {:ok, config} = load(path, @good)
    assert config.owner_uid == 1000
    assert config.target == "exos-example-1"
    assert config.router == %{socket: "/run/example/router.sock", uid: 950}
    assert {:ok, %{target: nil}} = load(path, Map.delete(@good, :target))
    # Only the key needs a domain, so a configuration without one is still good.
    assert config.domain == nil
    assert {:ok, %{domain: "a.example"}} = load(path, Map.put(@good, :domain, "a.example"))
  end

  test "refuses unusable choices", %{path: path} do
    for {doc, own, reason} <- [
          {"{", 960, "not valid JSON"},
          {%{@good | version: 2}, 960, "version"},
          {@good, 0, "must not run as root"},
          {@good, 1000, "owner_uid"},
          {%{@good | owner_uid: 0}, 960, "owner_uid"},
          {%{@good | owner_uid: "1000"}, 960, "owner_uid"},
          {%{@good | target: "exos example"}, 960, "target"},
          {Map.put(@good, :domain, "Example.internal"), 960, "domain"},
          {Map.put(@good, :domain, 1), 960, "domain"},
          {%{@good | router: nil}, 960, "router"},
          {%{@good | router: %{socket: "router.sock", uid: 950}}, 960, "router"}
        ] do
      assert {:error, message} = load(path, doc, own)
      assert message =~ reason
    end
  end

  # As ExOS has it in lib/exos/gateway/seed.ex.
  @exos ~r/\A(?=.{1,253}\z)[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*\z/

  test "accepts the same routing domains as ExOS" do
    long = Enum.map_join(1..4, ".", fn _ -> String.duplicate("a", 63) end)

    for {domain, good?} <- [
          {"macus.internal", true},
          {"a", true},
          {"a-b.0", true},
          {String.slice(long, 0, 253), true},
          {String.slice(long, 0, 254), false},
          {String.duplicate("a", 64), false},
          {"", false},
          {"-a", false},
          {"a-", false},
          {"a.", false},
          {".a", false},
          {"a..b", false},
          {"a_b", false},
          {"A", false},
          {"a\n", false},
          {"a b", false}
        ] do
      assert Config.domain?(domain) == good?
      assert Regex.match?(@exos, domain) == good?
    end

    for other <- [nil, 1, ["a"]], do: refute(Config.domain?(other))
  end

  test "refuses a file others can change", %{path: path} do
    writer = Local.own_uid()
    assert {:error, _} = Config.load(path, 960, writer)
    assert {:ok, _} = load(path, @good)

    # The mode is right, but the file belongs to someone else.
    assert {:error, "other accounts can change it"} = Config.load(path, 960, writer + 1)
    File.chmod!(path, 0o664)
    assert {:error, "other accounts can change it"} = Config.load(path, 960, writer)
    File.chmod!(path, 0o644)
    File.chmod!(Path.dirname(path), 0o777)
    assert {:error, "other accounts can replace it"} = Config.load(path, 960, writer)
    File.chmod!(Path.dirname(path), 0o755)
    link = path <> ".link"
    File.ln_s!(path, link)
    assert {:error, "not a regular file"} = Config.load(link, 960, writer)
  end

  test "finds local accounts", %{path: path} do
    File.write!(path, "root:x:0:0::/root:/bin/sh\nomacus:x:960:960::/:/usr/bin/nologin\n")
    assert Local.account("omacus", path) == {:ok, 960}
    assert Local.account("oma", path) == :error
  end
end

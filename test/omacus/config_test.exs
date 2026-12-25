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
          {%{@good | router: nil}, 960, "router"},
          {%{@good | router: %{socket: "router.sock", uid: 950}}, 960, "router"}
        ] do
      assert {:error, message} = load(path, doc, own)
      assert message =~ reason
    end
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

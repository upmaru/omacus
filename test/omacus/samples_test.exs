defmodule Omacus.SamplesTest do
  use ExUnit.Case, async: true
  alias Omacus.{Fixture, Samples}
  alias Omacus.Owner.Protocol

  @published "contracts/owner/v1"

  test "every published sample follows the contract" do
    assert length(Path.wildcard(@published <> "/*.jsonl")) == 8
    assert Samples.problems(@published) == []
  end

  test "a changed sample is found" do
    for {file, from, to} <- [
          {"status.jsonl", ~s("health":"failed"), ~s("health":"stopped")},
          {"status.jsonl", ~s("wait_seconds":10), ~s("wait_seconds":11)},
          {"silent.jsonl", ~s("wait_seconds":30), ~s("wait_seconds":20)},
          {"bad-request.jsonl", ~s("type":"pair"), ~s("type":"watch")},
          {"status.jsonl", ~s("client":"current"), ~s("client":"stale")},
          {"status.jsonl", ~s("exos-example-1"), ~s("exos-example-2")},
          {"status.jsonl", ~s({"from":"client","message":{"type":"watch"}}\n), ""},
          {"silent.jsonl", ~s("client":"stale"), ~s("client":"current")},
          {"silent.jsonl", ~s({"client":"stale"}\n), ""},
          {"target-changed.jsonl", ~s("client":"cleared"), ~s("client":"current")},
          {"target-changed.jsonl", ~s({"client":"cleared"}\n), ""},
          {"target-changed.jsonl", ~s("exos-example-2"), ~s("exos-example-1")},
          {"target-changed.jsonl", ~s({"closes":"client"}\n), ""},
          {"refused.jsonl", ~s("client":"refused"), ~s("client":"unsupported")},
          {"refused.jsonl", ~s("closes":"service"), ~s("closes":"client")},
          {"unsupported.jsonl", ~s("client":"unsupported"), ~s("client":"refused")},
          {"unsupported.jsonl", ~s("protocol":2), ~s("protocol":0)},
          {"accepted.jsonl", ~S(\"protocol\":1), ~S(\"protocol\":0)},
          {"rejected.jsonl", ~S(\"protocol\":0), ~S(\"protocol\":1)}
        ] do
      directory = Fixture.directory()
      File.cp_r!(@published, directory)
      path = Path.join(directory, file)
      text = File.read!(path)
      assert text =~ from
      File.write!(path, String.replace(text, from, to, global: false))
      assert [{^file, _, _} | _] = Samples.problems(directory)
    end
  end

  test "the service writes what the samples show" do
    hello = ~s({"type":"hello","protocol":1,"service_version":"0.1.0","capabilities":["status"]})
    assert same?(Protocol.hello("0.1.0"), hello)
    assert same?(Protocol.watch(), ~s({"type":"watch"}))
    assert same?(Protocol.error(:refused), ~s({"type":"error","code":"refused"}))

    status = ~s({"type":"status","target":"exos-example-1","health":"ready"})
    assert same?(Protocol.status("exos-example-1", "ready"), status)
    for text <- [hello, status], do: assert(File.read!(@published <> "/README.md") =~ text)
  end

  test "a line is at most 4,096 bytes with its line feed" do
    assert {:line, line, "x"} = Protocol.split(String.duplicate("a", 4_095) <> "\nx")
    assert byte_size(line) == 4_095
    assert Protocol.split(String.duplicate("a", 4_095)) == :more
    assert Protocol.split(String.duplicate("a", 4_096)) == :too_long
    assert Protocol.split(String.duplicate("a", 4_096) <> "\n") == :too_long
  end

  defp same?(line, text) do
    line = IO.iodata_to_binary(line)
    String.ends_with?(line, "\n") and JSON.decode!(line) == JSON.decode!(text)
  end
end

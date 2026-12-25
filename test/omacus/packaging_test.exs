defmodule Omacus.PackagingTest do
  use ExUnit.Case, async: true

  # The definitions are not Elixir, so nothing else keeps these two the same.
  test "the package names the protocol that the service speaks" do
    build = File.read!("packaging/build.py")
    [_, number] = Regex.run(~r/^OWNER_PROTOCOL = (\d+)$/m, build)

    %{"protocol" => spoken} =
      Omacus.Owner.Protocol.hello("0") |> IO.iodata_to_binary() |> JSON.decode!()

    assert String.to_integer(number) == spoken
  end

  test "the package has the name and the place that setup looks for" do
    definition = File.read!("packaging/omacus/PKGBUILD")
    assert definition =~ ~r/^pkgname=omacus$/m
    assert definition =~ ~s("$pkgdir#{Omacus.Install.program()}")
  end

  # The widget in the bar only accepts an exit code together with its error.
  test "the widget knows the answers of the status command" do
    widget = File.read!("packaging/omacus-shell/plugin/Status.js")

    expected =
      for [_, code, error] <- Regex.scan(~r/^  (\d+): \["(\w+)", "\w+"\],?$/m, widget),
          into: %{},
          do: {error, String.to_integer(code)}

    # Those of `omacus status` in docs/status.md. The others belong to other commands.
    actual =
      for [_, error, code] <-
            Regex.scan(~r/^    (\w+): \{(\d+), "/m, File.read!("lib/omacus/cli.ex")),
          String.to_integer(code) in 3..9,
          into: %{},
          do: {error, String.to_integer(code)}

    assert map_size(actual) == 7
    assert expected == actual

    assert [_, health] = Regex.run(~r/^var HEALTH = (\[.*\])$/m, widget)

    for health <- JSON.decode!(health) do
      line = Omacus.Owner.Protocol.status("exos-example-1", health) |> IO.iodata_to_binary()

      assert {:status, _, ^health} =
               Omacus.Owner.Protocol.reply(String.trim_trailing(line, "\n"), :status)
    end
  end

  test "every state of the widget has its words" do
    widget = File.read!("packaging/omacus-shell/plugin/Status.js")
    strings = JSON.decode!(File.read!("packaging/omacus-shell/plugin/i18n/en.json"))
    looks = Regex.scan(~r/^  (\w+): \{ word: "(\w+)"/m, widget)
    assert length(looks) == 15

    for [_, situation, word] <- looks,
        key <- ["word.#{word}", "heading.#{situation}", "sentence.#{situation}"],
        do: assert(is_binary(strings[key]), key)
  end
end

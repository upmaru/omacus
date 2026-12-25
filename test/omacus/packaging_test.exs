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
end

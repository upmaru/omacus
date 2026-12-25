# Opens the store of the installation key like the service does, but ends this program at
# a chosen point between two changes. The release has no such option.
#
#   omacusd eval 'Code.eval_file("/test/support/key_points.exs")' [POINT]
#
# Prints every point it reaches, and at the end the ID of the key.
wanted = List.first(System.argv())

at = fn point ->
  IO.puts("point #{point}")

  if wanted == to_string(point),
    do: System.cmd("kill", ["-KILL", System.pid()]) && Process.sleep(:infinity)
end

case Omacus.Key.Store.open(Omacus.Install.state(), at: at) do
  {:ok, public} -> IO.puts("key #{Omacus.Key.Export.key_id(public)}")
  {:error, text} -> IO.puts("none: #{text}") && System.halt(1)
end

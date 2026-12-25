# Makes a stand-in for every module in some directories of a release. Whoever loads one
# prints PLANTED and ends at once.
#
#   omacusd eval 'Code.eval_file("/test/support/stand_ins.exs")' TO FROM...
[to | from] = System.argv()
File.mkdir_p!(to)

for directory <- from, path <- Path.wildcard(directory <> "/*.beam") do
  module = path |> Path.basename(".beam") |> String.to_atom()

  call = fn name, arg ->
    {:call, 1, {:remote, 1, {:atom, 1, :erlang}, {:atom, 1, name}}, [arg]}
  end

  body = [call.(:display_string, {:string, 1, ~c"PLANTED\n"}), call.(:halt, {:integer, 1, 99})]

  {:ok, ^module, code} =
    :compile.forms([
      {:attribute, 1, :module, module},
      {:attribute, 1, :on_load, {:planted, 0}},
      {:function, 1, :planted, 0, [{:clause, 1, [], [], body}]}
    ])

  File.write!(Path.join(to, Path.basename(path)), code)
end

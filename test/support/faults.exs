# Runs a setup command of the release, but does something at chosen points between two
# changes. The release has no such option, so only code can ask for it.
#
#   omacusd eval 'Code.eval_file("/test/support/faults.exs")' [NAME STAGE ACTION]... -- COMMAND...
#
# ACTION is `fail`, `kill` or a shell command. The plan is approved and Incus is not asked.
# Every point is written to /tmp/points.
{faults, ["--" | command]} = Enum.split_while(System.argv(), &(&1 != "--"))
faults = Enum.chunk_every(faults, 3)
File.write!("/tmp/points", "")

at = fn name, stage ->
  File.write!("/tmp/points", "#{name} #{stage}\n", [:append])

  for [^name, wanted, action] <- faults, wanted == to_string(stage) do
    case action do
      "fail" -> raise "injected"
      "kill" -> System.cmd("kill", ["-KILL", System.pid()]) && Process.sleep(:infinity)
      shell -> {_, 0} = System.cmd("bash", ["-ec", shell])
    end
  end
end

ask = fn text ->
  case Regex.run(~r/type: (apply [0-9a-f]{16})\n/, text) do
    [_, phrase] -> phrase <> "\n"
    nil -> "\n"
  end
end

# Whenever the record is written, the disk must know of all removals before that.
# Otherwise something could come back after a power loss, with nothing to say whose it is.
alias Omacus.Setup.{Machine, Record}
parent = self()

watch = fn watch, waiting ->
  receive do
    {:trace, _, :call, {File, _, [path]}} ->
      result = receive(do: ({:trace, _, :return_from, {File, _, 1}, result} -> result))
      watch.(watch, if(result == :ok, do: [Path.dirname(path) | waiting], else: waiting))

    {:trace, _, :call, {Machine, :cmd, [tool, _]}} when tool in ["userdel", "groupdel"] ->
      watch.(watch, ["/etc" | waiting])

    {:trace, _, :call, {Machine, :sync!, [directory]}} ->
      watch.(watch, Enum.reject(waiting, &(&1 == directory)))

    {:trace, _, :call, {Record, :save!, _}} ->
      if waiting != [], do: IO.puts("NOT ON THE DISK: #{inspect(waiting)}")
      watch.(watch, waiting)

    {:trace, _, :call, _} ->
      watch.(watch, waiting)

    {:trace, _, :return_from, _, _} ->
      watch.(watch, waiting)

    :done ->
      if waiting != [], do: IO.puts("NOT ON THE DISK: #{inspect(waiting)}")
      send(parent, :watched)
  end
end

watcher = spawn_link(fn -> watch.(watch, []) end)
for module <- [File, Machine, Record], do: Code.ensure_loaded!(module)

for call <- [
      {File, :rm, 1},
      {File, :rmdir, 1},
      {Machine, :cmd, 2},
      {Machine, :sync!, 1},
      {Record, :save!, 1}
    ],
    do: 1 = :erlang.trace_pattern(call, [{:_, [], [{:return_trace}]}], [:local])

:erlang.trace(self(), true, [:call, {:tracer, watcher}])
{code, out, err} = Omacus.CLI.run(command, at: at, ask: ask)
:erlang.trace(self(), false, [:call])
send(watcher, :done)
receive do: (:watched -> :ok)
if File.read!("/proc/self/maps") =~ "teals", do: IO.puts("ROOT LOADED TEALS")
IO.write(out <> err)
System.halt(code)

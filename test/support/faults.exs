# Runs a setup command of the release, but does something at chosen points between two
# changes. The release has no such option, so only code can ask for it.
#
#   omacusd eval 'Code.eval_file("/test/support/faults.exs")' [NAME STAGE ACTION]... -- COMMAND...
#
# ACTION is `fail`, `kill` or a shell command. The question is answered with yes, and
# every point is written to /tmp/points.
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
  [_, phrase] = Regex.run(~r/type: (apply [0-9a-f]{16})\n/, text)
  phrase <> "\n"
end

{code, out, err} = Omacus.CLI.run(command, at: at, ask: ask)
IO.write(out <> err)
System.halt(code)

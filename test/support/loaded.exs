# Runs a command of the release and says whether that loaded the library of Teals.
#
#   omacusd eval 'Code.eval_file("/test/support/loaded.exs")' COMMAND...
{_, out, err} = Omacus.CLI.run(System.argv())
IO.puts(out <> err)
loaded? = File.read!("/proc/self/maps") =~ "teals" or :code.is_loaded(Teals.Native) != false
IO.puts(if loaded?, do: "LOADED", else: "NOT LOADED")

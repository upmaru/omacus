defmodule Omacus.CLI do
  @moduledoc "The `omacus` command."
  alias Omacus.Owner.Client
  alias Omacus.Setup.Record

  @usage """
  Usage: omacus status [--json]
         omacus setup check [--json] [--router PATH]
         omacus setup plan --target ID [--owner ACCOUNT] [--router PATH] [--json]
         omacus setup review FILE
         omacus setup apply FILE
         omacus setup undo

  status        Shows the selected target and whether its service can reach ExOS.
  setup check   Says whether Omacus can be set up on this computer.
  setup plan    Shows what setup would change.
  setup review  Checks a plan saved with --json again and asks you to approve it.
  setup apply   Asks you to approve a saved plan and then makes its changes.
  setup undo    Removes what an interrupted setup created.

  Only apply and undo change anything. Both need root and the installed package.
  """

  # Exit codes are part of the command. Add new ones, never reuse one. Those from
  # 10 are in `Omacus.Setup.Command`.
  @failures %{
    not_set_up: {3, "Omacus is not set up on this computer."},
    not_running: {4, "The Omacus service is not running."},
    unverified: {5, "Another program may be answering in place of the Omacus service."},
    refused: {6, "This account is not the owner of this Omacus installation."},
    unsupported: {7, "The Omacus service uses another protocol version. Update Omacus."},
    unreadable: {8, "The Omacus service sent a reply that does not follow the contract."},
    lost: {9, "The Omacus service did not answer."}
  }

  def main(args) do
    # `bin/omacus` names its run, so that after a signal it can undo that one and no other.
    run = System.get_env("OMACUS_RUN")
    {code, out, err} = run(args, if(Record.run?(run), do: [run: run], else: []))
    IO.write(out)
    IO.write(:stderr, err)
    System.halt(code)
  end

  @doc "Returns the exit code and what to print. A status that was read is a success, whatever it says."
  def run(args, opts \\ [])
  def run(["status"], opts), do: opts |> Client.status() |> show(false)
  def run(["status", "--json"], opts), do: opts |> Client.status() |> show(true)
  def run([help], _opts) when help in ["help", "--help", "-h"], do: {0, @usage, ""}

  def run(["setup" | args], opts) do
    with :usage <- Omacus.Setup.Command.run(args, opts), do: {2, "", @usage}
  end

  def run(_args, _opts), do: {2, "", @usage}

  defp show({:ok, target, health}, true),
    do: {0, JSON.encode!(%{target: target, health: health}) <> "\n", ""}

  defp show({:ok, target, health}, false),
    do: {0, "Target  #{target}\nHealth  #{health}: #{explain(health)}\n", ""}

  defp show({:error, reason}, json?) do
    {code, text} = Map.fetch!(@failures, reason)
    {code, if(json?, do: JSON.encode!(%{error: reason}) <> "\n", else: ""), text <> "\n"}
  end

  defp explain("starting"), do: "the first check of the ExOS router has not finished"
  defp explain("ready"), do: "the ExOS router answers"
  defp explain("failed"), do: "the ExOS router cannot be used, see the service log"
end

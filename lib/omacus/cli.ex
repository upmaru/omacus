defmodule Omacus.CLI do
  @moduledoc "The `omacus` command."
  alias Omacus.Owner.Client
  alias Omacus.Setup.{Check, Host}

  @usage """
  Usage: omacus status [--json]
         omacus setup check [--json] [--router PATH]

  status       Shows the selected target and whether its service can reach ExOS.
  setup check  Says whether Omacus can be set up on this computer. Changes nothing.
  """

  # Exit codes are part of the command. Add new ones, never reuse one.
  @failures %{
    not_set_up: {3, "Omacus is not set up on this computer."},
    not_running: {4, "The Omacus service is not running."},
    unverified: {5, "Another program may be answering in place of the Omacus service."},
    refused: {6, "This account is not the owner of this Omacus installation."},
    unsupported: {7, "The Omacus service uses another protocol version. Update Omacus."},
    unreadable: {8, "The Omacus service sent a reply that does not follow the contract."},
    lost: {9, "The Omacus service did not answer."}
  }

  @results %{
    suitable: {0, "Omacus can be set up on this computer."},
    unsuitable: {10, "Omacus cannot be set up on this computer yet."},
    unknown: {11, "Could not tell whether Omacus can be set up on this computer."}
  }

  def main(args) do
    {code, out, err} = run(args)
    IO.write(out)
    IO.write(:stderr, err)
    System.halt(code)
  end

  @doc "Returns the exit code and what to print. A status that was read is a success, whatever it says."
  def run(args, opts \\ [])
  def run(["status"], opts), do: opts |> Client.status() |> show(false)
  def run(["status", "--json"], opts), do: opts |> Client.status() |> show(true)
  def run([help], _opts) when help in ["help", "--help", "-h"], do: {0, @usage, ""}

  def run(["setup", "check" | args], opts) do
    case OptionParser.parse(args, strict: [json: :boolean, router: :string]) do
      {given, [], []} -> check(given, opts)
      _ -> {2, "", @usage}
    end
  end

  def run(_args, _opts), do: {2, "", @usage}

  defp check(given, opts) do
    {json?, given} = Keyword.pop(given, :json, false)

    if String.starts_with?(given[:router] || "/", "/") do
      findings = opts |> Keyword.merge(given) |> Host.facts() |> Check.findings()
      result = Check.result(findings)
      {code, text} = Map.fetch!(@results, result)

      if json?,
        do: {code, JSON.encode!(%{result: result, findings: findings}) <> "\n", ""},
        else: {code, Enum.map_join(findings, &finding/1) <> "\n" <> text <> "\n", ""}
    else
      {2, "", "--router needs an absolute path.\n"}
    end
  end

  defp finding(%{check: check, result: result, found: found, why: why}) do
    name = check |> to_string() |> String.replace("_", " ")
    "#{String.pad_trailing(to_string(result), 9)}#{name}: #{found}\n         #{why}\n"
  end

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

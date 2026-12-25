defmodule Omacus.Samples do
  @moduledoc "Checks sample files against the rules both ends of the protocol use."
  alias Omacus.Owner.Protocol

  @reports ~w(current cleared stale refused unsupported)

  @doc "Every problem in a directory of samples, as `{file, line, problem}`."
  def problems(directory) do
    for path <- Path.wildcard(Path.join(directory, "*.jsonl")),
        file = Path.basename(path),
        problem <- check(file, path |> File.read!() |> String.split("\n", trim: true)),
        do: Tuple.insert_at(problem, 0, file)
  end

  defp check(file, lines) when file in ["accepted.jsonl", "rejected.jsonl"] do
    for {text, number} <- Enum.with_index(lines, 1),
        sample = JSON.decode!(text),
        expected = %{"hello" => :hello, "status" => :status}[sample["expects"]],
        reply = Protocol.reply(sample["line"], expected),
        reply == {:error, :unreadable} != (file == "rejected.jsonl"),
        do: {number, sample["why"]}
  end

  defp check(_file, lines) do
    {_, problems} =
      lines
      |> Enum.with_index(1)
      |> Enum.reduce({%{expects: :hello, asked: nil, quiet: 0}, []}, fn {text, number},
                                                                        {state, problems} ->
        case step(JSON.decode!(text), state) do
          {:error, problem} -> {state, [{number, problem} | problems]}
          state -> {state, problems}
        end
      end)

    problems
  end

  defp step(%{"from" => "service", "message" => message}, state) do
    case Protocol.reply(JSON.encode!(message), state.expects) do
      {:error, :unreadable} -> {:error, "a client cannot read this"}
      {:error, :bad_request} when state.asked != :bad_request -> {:error, "nothing was wrong"}
      _ when state.quiet > 10 -> {:error, "the service was silent for too long"}
      _ -> %{state | expects: :status, quiet: 0}
    end
  end

  defp step(%{"from" => "client", "message" => message}, %{asked: nil} = state),
    do: %{state | asked: Protocol.request(JSON.encode!(message))}

  defp step(%{"wait_seconds" => seconds}, state), do: %{state | quiet: state.quiet + seconds}

  defp step(%{"client" => "stale"}, %{quiet: quiet}) when quiet < 30,
    do: {:error, "not silent for long enough"}

  defp step(%{"client" => report}, state) when report in @reports, do: state
  defp step(%{"closes" => side}, state) when side in ["service", "client"], do: state
  defp step(_, _), do: {:error, "not a step"}
end

defmodule Omacus.Samples do
  @moduledoc "Checks sample files against the rules both ends of the protocol use."
  alias Omacus.Owner.Protocol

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

  # Follow the conversation and work out what the client must report.
  defp check(_file, lines) do
    start = %{asked: nil, greeted: false, quiet: 0, target: nil, report: nil, told: nil, by: nil}

    {state, problems} =
      lines
      |> Enum.with_index(1)
      |> Enum.reduce({start, []}, fn {text, number}, {state, problems} ->
        case step(JSON.decode!(text), state) do
          {:error, problem} -> {state, [{number, problem} | problems]}
          state -> {state, problems}
        end
      end)

    Enum.reverse(problems) ++ for(problem <- unfinished(state), do: {length(lines), problem})
  end

  defp unfinished(state) do
    if(state.by, do: [], else: ["nobody closes the connection"]) ++
      if state.report in [nil, "current", state.told],
        do: [],
        else: ["the client never reports #{state.report}"]
  end

  defp step(%{"client" => report}, %{report: report} = state), do: %{state | told: report}
  defp step(%{"client" => _}, state), do: {:error, "the client reports #{inspect(state.report)}"}
  defp step(_, %{by: by}) when by != nil, do: {:error, "the connection is closed"}

  defp step(%{"from" => "service", "message" => message}, state) do
    expects = if state.greeted, do: :status, else: :hello

    case Protocol.reply(JSON.encode!(message), expects) do
      {:error, :unreadable} -> {:error, "a client cannot read this"}
      _ when state.quiet > 10 -> {:error, "the service was silent for too long"}
      reply -> receive_reply(reply, %{state | greeted: true, quiet: 0})
    end
  end

  defp step(%{"from" => "client", "message" => message}, %{asked: nil} = state) do
    if state.greeted and state.report == nil,
      do: %{state | asked: Protocol.request(JSON.encode!(message))},
      else: {:error, "the client may not ask now"}
  end

  defp step(%{"wait_seconds" => seconds}, state) do
    quiet = state.quiet + seconds
    stale? = quiet >= 30 and state.report == "current"
    %{state | quiet: quiet, report: if(stale?, do: "stale", else: state.report)}
  end

  defp step(%{"closes" => side}, state) when side in ["service", "client"] do
    if side == closer(state),
      do: %{state | by: side},
      else: {:error, "the other side closes"}
  end

  defp step(_, _), do: {:error, "not a step"}

  defp receive_reply(:hello, state), do: state
  defp receive_reply({:error, :unsupported}, state), do: %{state | report: "unsupported"}

  defp receive_reply({:error, :refused}, %{asked: nil, target: nil} = state),
    do: %{state | report: "refused"}

  defp receive_reply({:error, :bad_request}, %{asked: :bad_request} = state), do: state
  defp receive_reply({:error, _}, _), do: {:error, "nothing was wrong"}

  defp receive_reply({:status, target, _}, %{asked: :watch, report: report} = state)
       when report in [nil, "current"] do
    changed? = state.target not in [nil, target]
    %{state | target: target, report: if(changed?, do: "cleared", else: "current")}
  end

  defp receive_reply({:status, _, _}, _), do: {:error, "the client did not ask for this"}

  # The service closes after an error. In every other sample the client does.
  defp closer(%{asked: :bad_request}), do: "service"
  defp closer(%{report: "refused"}), do: "service"
  defp closer(_), do: "client"
end

defmodule Omacus.Owner.Protocol do
  @moduledoc """
  Protocol version 1 of the owner socket, for both ends. The rules are in the
  `owner-contract` specification and the examples in `contracts/owner/v1`.
  """

  @version 1
  # Including the line feed.
  @max_line 4_096
  @health ~w(starting ready failed)
  @errors %{"refused" => :refused, "bad_request" => :bad_request}

  def hello(service_version) do
    line(%{
      type: "hello",
      protocol: @version,
      service_version: service_version,
      capabilities: ["status"]
    })
  end

  def watch, do: line(%{type: "watch"})
  def status(target, health), do: line(%{type: "status", target: target, health: health})
  def error(code) when code in [:refused, :bad_request], do: line(%{type: "error", code: code})

  @doc "Take one line off the received bytes."
  def split(buffer) do
    case :binary.split(buffer, "\n") do
      [line, rest] when byte_size(line) < @max_line -> {:line, line, rest}
      [part] when byte_size(part) < @max_line -> :more
      _ -> :too_long
    end
  end

  @doc "What the service makes of the client's only request."
  def request(line) do
    case JSON.decode(line) do
      {:ok, %{"type" => "watch"}} -> :watch
      _ -> :bad_request
    end
  end

  @doc """
  What a client makes of a line while it waits for `:hello` or `:status`:
  `:hello`, `{:status, target, health}` or `{:error, reason}`.
  """
  def reply(line, expected) do
    case JSON.decode(line) do
      {:ok, %{"type" => "error", "code" => code}} when is_map_key(@errors, code) ->
        {:error, @errors[code]}

      {:ok, %{"type" => "hello"} = message} when expected == :hello ->
        hello_reply(message)

      {:ok, %{"type" => "status", "target" => target, "health" => health}}
      when expected == :status and health in @health ->
        if target?(target), do: {:status, target, health}, else: {:error, :unreadable}

      _ ->
        {:error, :unreadable}
    end
  end

  @doc "Whether this is an ExOS host ID."
  def target?(target),
    do: is_binary(target) and String.match?(target, ~r/\A[A-Za-z0-9._:-]{1,128}\z/)

  # Look at nothing else before the version is known.
  defp hello_reply(%{"protocol" => @version} = message) do
    with %{"service_version" => version, "capabilities" => capabilities} <- message,
         true <- is_binary(version) and String.match?(version, ~r/\A[ -~]{1,64}\z/),
         true <- is_list(capabilities) and Enum.all?(capabilities, &is_binary/1),
         true <- "status" in capabilities do
      :hello
    else
      _ -> {:error, :unreadable}
    end
  end

  defp hello_reply(%{"protocol" => other}) when is_integer(other) and other in 1..65_535,
    do: {:error, :unsupported}

  defp hello_reply(_), do: {:error, :unreadable}

  defp line(message), do: [JSON.encode_to_iodata!(message), ?\n]
end

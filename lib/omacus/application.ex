defmodule Omacus.Application do
  @moduledoc """
  The headless service. It runs without a desktop session or a central account.
  """
  use Application
  require Logger

  @impl true
  def start(_type, _args) do
    load_code()
    path = Omacus.Install.config()

    case Omacus.Config.load(path, Omacus.Local.own_uid()) do
      {:ok, config} -> Supervisor.start_link(children(config), options())
      {:error, reason} -> {:error, "#{path}: #{reason}"}
    end
  end

  # Everything but Teals, which may be missing. Nothing is then left to load later, when an
  # upgrade may have replaced the files.
  defp load_code do
    for app <- [:omacus | for({app, _, _} <- Application.started_applications(), do: app)],
        do: :code.ensure_modules_loaded(Application.spec(app, :modules))
  end

  @doc "Everything the service runs. `opts` lets tests use another directory and shorter times."
  def children(config, opts \\ [])

  def children(%{target: nil}, _opts) do
    Logger.warning("No target is selected, so the owner socket is not published")
    []
  end

  def children(config, opts) do
    router = config.router
    check = Keyword.get(opts, :check, fn -> Omacus.Router.check(router.socket, router.uid) end)

    [
      {Omacus.Health, Keyword.merge([check: check], Keyword.take(opts, [:interval, :limit]))},
      {Task.Supervisor, name: Omacus.Owner.Connections, max_children: 16},
      {Omacus.Owner.Listener,
       Keyword.merge([owner_uid: config.owner_uid, target: config.target], opts)},
      # Last, so that nothing else depends on it.
      {Omacus.Key, Keyword.merge([target: config.target, domain: config.domain], opts)}
    ]
  end

  @doc "A restarted part takes down what depends on it, so no client keeps an old status."
  def options, do: [strategy: :rest_for_one, name: Omacus.Supervisor]
end

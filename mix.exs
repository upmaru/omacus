defmodule Omacus.MixProject do
  use Mix.Project

  def project do
    [
      app: :omacus,
      version: "0.1.0-dev",
      elixir: "~> 1.19",
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      start_permanent: Mix.env() == :prod,
      # ExOS prescribes Teals for the installation key. Only that uses it, so nothing of it
      # is started: it would bring clients for the web.
      deps: [{:teals, "0.3.0", runtime: false}],
      # The release script is the service. `bin/omacus` is the owner's command.
      releases: [
        omacusd: [
          applications: [omacus: :permanent, teals: :load],
          include_executables_for: [:unix]
        ]
      ]
    ]
  end

  # Tests start the parts they need with their own paths and accounts.
  def application do
    if Mix.env() == :test,
      do: [extra_applications: [:crypto, :logger]],
      else: [mod: {Omacus.Application, []}, extra_applications: [:crypto, :logger]]
  end
end

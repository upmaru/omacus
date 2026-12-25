defmodule Omacus.MixProject do
  use Mix.Project

  def project do
    [
      app: :omacus,
      version: "0.1.0-dev",
      elixir: "~> 1.19",
      elixirc_paths: if(Mix.env() == :test, do: ["lib", "test/support"], else: ["lib"]),
      start_permanent: Mix.env() == :prod,
      # The release script is the service. `bin/omacus` is the owner's command.
      releases: [omacusd: [applications: [omacus: :permanent], include_executables_for: [:unix]]]
    ]
  end

  # Tests start the parts they need with their own paths and accounts.
  def application do
    if Mix.env() == :test,
      do: [extra_applications: [:crypto, :logger]],
      else: [mod: {Omacus.Application, []}, extra_applications: [:crypto, :logger]]
  end
end

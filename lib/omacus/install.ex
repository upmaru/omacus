defmodule Omacus.Install do
  @moduledoc """
  Where an installed Omacus lives. The service, its clients and the setup plan
  all take these from here, so that they cannot disagree.
  """
  @version Mix.Project.config()[:version]

  def version, do: @version

  @doc "The account and group the service runs as. Clients recognize the service by it."
  def account, do: "omacus"

  @doc "Says who the owner is and which router to use. Only root may change it."
  def config, do: "/etc/omacus/service.json"

  @doc "Holds the owner socket while the service runs."
  def runtime, do: "/run/omacus"

  @doc "Private to the service, for its key and receipts."
  def state, do: "/var/lib/omacus"

  @doc "What setup created. Only root can write it, so the service cannot."
  def record, do: "/var/lib/omacus-setup.json"

  @doc "The release, as the package installs it."
  def program, do: "/usr/lib/omacus"

  def unit, do: "omacus.service"
end

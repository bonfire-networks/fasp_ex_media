# SPDX-License-Identifier: LGPL-3.0-only

defmodule Fasp.Media.MixProject do
  use Mix.Project

  def project do
    [
      app: :fasp_ex_media,
      description:
        "Remote Media Storage (RMS) capability for fasp_ex: the client calls to a provider's media endpoints",
      version: "0.1.0",
      elixir: "~> 1.15",
      elixirc_paths: elixirc_paths(Mix.env()),
      start_permanent: Mix.env() == :prod,
      deps: deps(),
      package: package()
    ]
  end

  def application do
    [
      extra_applications: [:logger]
    ]
  end

  defp deps do
    [
      {:fasp_ex, path: "../fasp_ex"}
    ]
  end

  # the tests reuse the support modules of fasp_ex (in-memory adapter, signed responses)
  defp elixirc_paths(:test), do: ["lib", Path.expand("../fasp_ex/test/support", __DIR__)]
  defp elixirc_paths(_), do: ["lib"]

  defp package do
    [
      licenses: ["LGPL-3.0-only"],
      links: %{}
    ]
  end
end

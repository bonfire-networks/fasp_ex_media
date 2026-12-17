# SPDX-License-Identifier: LGPL-3.0-only

defmodule Fasp.Media.Capability do
  @moduledoc """
  The `rms` capability's details for `Fasp.Client.Capabilities.details/2`, read from `GET /rms/v0/features`. Map it in the app's config with `config :fasp_ex, capabilities: %{"rms" => Fasp.Media.Capability}`, as this library's `config/config.exs` does for its own tests: that file does not reach an app, since Mix loads only the root project's config. Without the line, `Fasp.Client.Capabilities.details/2` gives `{:error, :unknown_capability}` for `"rms"`.
  """

  @behaviour Fasp.Capability

  alias Fasp.Media.Client

  @doc """
  Sends `GET /rms/v0/features` (`Fasp.Media.Client.features/1`) and returns `{:ok, [content_types: types, representations: representations, content_security_policy_hosts: hosts]}`, or its error as it is.

  Each representation is its type, followed by `": "` and its variants when the provider lists them as strings (`"placeholder: blurhash, thumbhash"`); variants of another shape are left out. A provider may refuse the request until `rms` is enabled: the error is then returned, not an empty list. It makes a request on each call: cache the answer.
  """
  @impl true
  def details(%Fasp.Peer{} = peer) do
    with {:ok, features} <- Client.features(peer) do
      {:ok,
       [
         content_types: features.content_types,
         representations: Enum.map(features.representations, &representation/1),
         content_security_policy_hosts: features.content_security_policy_hosts
       ]}
    end
  end

  defp representation(%{type: type, variants: [_ | _] = variants}) do
    case Enum.filter(variants, &is_binary/1) do
      [] -> type
      names -> type <> ": " <> Enum.join(names, ", ")
    end
  end

  defp representation(%{type: type}), do: type
end

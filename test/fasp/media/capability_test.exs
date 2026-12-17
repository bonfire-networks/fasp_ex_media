# SPDX-License-Identifier: LGPL-3.0-only

defmodule Fasp.Media.CapabilityTest do
  # Tesla.Mock is per process
  use ExUnit.Case, async: false

  import Fasp.SignedResponse
  alias Fasp.{Keys, Peer}
  alias Fasp.Media.Capability

  @base "https://fasp.example.com/fasp"

  setup do
    {:ed_pri, :ed25519, fasp_pub, _} = fasp_key = Keys.generate()

    peer = %Peer{
      role: :client,
      base_url: @base,
      local_id: "our-faspid",
      remote_id: "srv-1",
      private_key: Keys.generate(),
      remote_public_key: {:ed_pub, :ed25519, fasp_pub},
      state: :registered
    }

    %{peer: peer, fasp_key: fasp_key}
  end

  defp respond(fasp_key, status, body) do
    Tesla.Mock.mock(fn _env -> signed_response(status, Jason.encode!(body), fasp_key) end)
  end

  # the spec's features example
  defp spec_features do
    %{
      "contentSecurityPolicy" => %{"hosts" => ["https://fasp.example", "https://fasp-example.com"]},
      "contentTypes" => ["image/png", "image/webp", "image/jpeg", "image/gifv"],
      "representations" => [
        %{"type" => "placeholder", "variants" => ["blurhash"]},
        %{"type" => "image"}
      ]
    }
  end

  # the JSON of rms_fasp at f1d102e, copied from app/controllers/fasp/rms/v0/features_controller.rb
  defp rms_fasp_features do
    %{
      "contentSecurityPolicy" => %{"hosts" => ["https://fasp.example"]},
      "contentTypes" => ["image/gif", "image/jpeg", "image/jxl", "image/png", "image/webp"],
      "representations" => [%{"type" => "image"}]
    }
  end

  test "the spec's features give content types, representations and CSP hosts, in that order", %{
    peer: peer,
    fasp_key: key
  } do
    respond(key, 200, spec_features())

    assert {:ok,
            [
              content_types: ["image/png", "image/webp", "image/jpeg", "image/gifv"],
              representations: ["placeholder: blurhash", "image"],
              content_security_policy_hosts: ["https://fasp.example", "https://fasp-example.com"]
            ]} = Capability.details(peer)
  end

  test "rms_fasp's answer gives the image representation alone", %{peer: peer, fasp_key: key} do
    respond(key, 200, rms_fasp_features())

    assert {:ok, details} = Capability.details(peer)
    assert details[:representations] == ["image"]
    assert details[:content_security_policy_hosts] == ["https://fasp.example"]
  end

  test "an error of features/1 is returned as it is", %{peer: peer, fasp_key: key} do
    respond(key, 401, %{})
    assert {:error, {:unexpected_status, 401}} = Capability.details(peer)

    Tesla.Mock.mock(fn _ -> {:error, :timeout} end)
    assert {:error, :timeout} = Capability.details(peer)
  end
end

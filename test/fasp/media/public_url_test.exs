# SPDX-License-Identifier: LGPL-3.0-only

defmodule Fasp.Media.PublicUrlTest do
  use ExUnit.Case, async: true

  alias Fasp.{Keys, Peer}
  alias Fasp.Media.PublicUrl

  defp peer(base_url) do
    %Peer{
      role: :client,
      base_url: base_url,
      local_id: "our-faspid",
      remote_id: "srv-1",
      private_key: Keys.generate(),
      state: :registered
    }
  end

  # the signature in the URL, decoded, and the public key it must verify with
  defp sig_of(url) do
    [_, sig] = Regex.run(~r{/rms/v0/p/[^/]+/[^/]+/([^/.]+)}, url)
    {:ok, decoded} = Base.url_decode64(sig, padding: true)
    decoded
  end

  defp verifies?(%Peer{private_key: {:ed_pri, :ed25519, public, _}}, url, signed_string) do
    :public_key.verify(
      :crypto.hash(:sha256, signed_string),
      :none,
      sig_of(url),
      {:ed_pub, :ed25519, public}
    )
  end

  test "the URL has the provider's path, the namespace, the id, the signature and the extension" do
    peer = peer("https://fasp.example.com/fasp")
    url = PublicUrl.build(peer, "ns1", "abc", "png")

    assert "https://fasp.example.com/fasp/rms/v0/p/ns1/abc/" <> rest = url
    assert String.ends_with?(rest, ".png")
  end

  test "the signature covers the URL up to the signature, with the base path" do
    peer = peer("https://fasp.example.com/fasp")
    url = PublicUrl.build(peer, "ns1", "abc", "png")

    assert verifies?(peer, url, "https://fasp.example.com/fasp/rms/v0/p/ns1/abc")
    refute verifies?(peer, url, "https://fasp.example.com/rms/v0/p/ns1/abc")
    refute verifies?(peer, url, "https://fasp.example.com/fasp/rms/v0/p/ns1/other")
  end

  test "another extension of the same media has the same signature" do
    peer = peer("https://fasp.example.com/fasp")

    assert sig_of(PublicUrl.build(peer, "ns1", "abc", "png")) ==
             sig_of(PublicUrl.build(peer, "ns1", "abc", "jpg"))
  end

  test "a different id has a different signature" do
    peer = peer("https://fasp.example.com/fasp")

    refute sig_of(PublicUrl.build(peer, "ns1", "abc", "png")) ==
             sig_of(PublicUrl.build(peer, "ns1", "abd", "png"))
  end

  test "a non-default port is in the signed string and the URL" do
    peer = peer("https://fasp.example.com:8443/fasp")
    url = PublicUrl.build(peer, "ns1", "abc", "png")

    assert String.starts_with?(url, "https://fasp.example.com:8443/fasp/rms/v0/p/ns1/abc/")
    assert verifies?(peer, url, "https://fasp.example.com:8443/fasp/rms/v0/p/ns1/abc")
  end

  test "http stays http" do
    peer = peer("http://localhost:3000/fasp")
    url = PublicUrl.build(peer, "ns1", "abc", "png")

    assert String.starts_with?(url, "http://localhost:3000/fasp/rms/v0/p/ns1/abc/")
    assert verifies?(peer, url, "http://localhost:3000/fasp/rms/v0/p/ns1/abc")
  end

  test "an id with a character to encode is encoded in the URL" do
    peer = peer("https://fasp.example.com/fasp")
    url = PublicUrl.build(peer, "ns1", "a b/c", "png")

    assert String.starts_with?(url, "https://fasp.example.com/fasp/rms/v0/p/ns1/a%20b%2Fc/")
    refute url =~ "a b"
    # the provider verifies the request URL as it receives it, so the signed string holds the id encoded
    assert verifies?(peer, url, "https://fasp.example.com/fasp/rms/v0/p/ns1/a%20b%2Fc")
  end
end

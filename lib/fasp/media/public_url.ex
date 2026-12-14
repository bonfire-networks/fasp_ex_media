# SPDX-License-Identifier: LGPL-3.0-only

defmodule Fasp.Media.PublicUrl do
  @moduledoc """
  The public URL at which a media provider serves a media it stores for us, built here and signed by us (the provider only checks our signature, it cannot make a valid URL itself).

  This module is the one place that knows the path. It follows what the reference provider (rms_fasp) serves today.

  TODO: follow the spec's `/rms/v0/p/:namespace/:id/:sig[.ext]` once the provider does. Today's differences from it:
  - the provider's path is under its `base_url` (`/fasp/rms/v0/p/...`), as the spec's other paths are, and the signed string is the URL up to the signature, base path included and with the namespace and id URI-encoded (`<base_url>/rms/v0/p/<namespace>/<id>`), as the reference provider verifies it; the spec's example has no base path
  - the extension is required (the spec: optional)
  - the sizes (`/r/image` with its width hint `wh`, the spec's only size option) and `/r/placeholder/:variant` are not built: the provider only snaps `wh` to four fixed sizes, and none of this is decided on our side
  - the signature is the URL-safe Base64 (padded) of an Ed25519 signature over the SHA-256 of the signed string
  """

  alias Fasp.Peer

  @doc """
  The URL of the media `id` (the provider's id for it) in our `namespace` (`Fasp.Media.Client.namespace/1`), as `ext`: `<base_url>/rms/v0/p/<namespace>/<id>/<sig>.<ext>`.

  The signature is computed here with the peer's private key, so no request is made. It covers the namespace and the id only, so one signature serves every extension of a media. It does not expire.

  `ext` is the media's own type (eg. `"png"`, as `Bonfire.Files.MimeTypes.canonical_extension/1` gives): the provider converts to the format named by it.

  TODO: drop the extension once the provider accepts none (the spec's `[.ext]`), so that it can negotiate the format from the viewer's `Accept` header. Choosing or converting formats is the provider's job: this client asks for no format of its own, so do not add a format choice here.

  Limits: `base_url` must have a scheme and host. A provider that serves another path (one on the spec's) answers 404 for this URL; the URL gives no sign of that. An `id` or `namespace` is URI-encoded in the URL, and signed encoded. A provider that verifies a URL without its base path (as an older reference provider did) refuses every URL built here.

  TODO: a `wh` option for `/r/image?wh=<width>` (sizes), once it is decided which sizes a client sends.
  """
  def build(%Peer{base_url: base_url, private_key: private_key}, namespace, id, ext)
      when is_binary(namespace) and is_binary(id) and is_binary(ext) do
    %URI{scheme: scheme, host: host, port: port, path: path} = URI.parse(base_url)
    origin = origin(scheme, host, port)

    base = String.trim_trailing(path || "", "/")

    # TODO: ask upstream whether the signed string includes the provider's base path: the reference provider verifies the request URL cut before the signature (so with the base path and the id as encoded), while the spec's example signs a URL with no base path
    signed = "#{origin}#{base}/rms/v0/p/#{encode(namespace)}/#{encode(id)}"

    sig =
      signed
      |> then(&:crypto.hash(:sha256, &1))
      |> :public_key.sign(:none, private_key)
      |> Base.url_encode64(padding: true)

    "#{signed}/#{sig}.#{ext}"
  end

  defp origin(scheme, host, port) do
    if port in [nil, URI.default_port(scheme)],
      do: "#{scheme}://#{host}",
      else: "#{scheme}://#{host}:#{port}"
  end

  defp encode(part), do: URI.encode(part, &URI.char_unreserved?/1)
end

# SPDX-License-Identifier: LGPL-3.0-only

defmodule Fasp.Media.Client do
  @moduledoc """
  Client role of the Remote Media Storage (`rms`) capability: signed calls to the media endpoints of a provider, with the JSON of each answer read into a map.

  Each function makes one `Fasp.SignedRequest.request/4` call and returns `{:ok, parsed}`, `{:error, {:unexpected_status, status}}`, `{:error, :invalid_response}` when the body does not have the expected shape, or a `Fasp.SignedRequest.request/4` error. The paths are relative to the `base_url` of the peer.

  The reference provider (rms_fasp) still sends some keys of an older draft. They are read too, and a warning naming the key and the provider is logged when one is used.
  """

  require Logger

  alias Fasp.{Peer, SignedRequest}

  @doc """
  Sends `GET /rms/v0/features`.

  Returns `{:ok, %{content_security_policy_hosts: hosts, content_types: types, representations: representations}}`, where each representation is `%{type: type}` plus `variants: variants` when the provider lists them.
  """
  def features(%Peer{} = peer) do
    with {:ok, %{} = body} <- fetch(peer, :get, "/rms/v0/features", nil, 200) do
      {:ok, parse_features(peer, body)}
    end
  end

  @doc """
  Sends `GET /rms/v0/namespace`.

  Returns `{:ok, namespace}`, the namespace the provider assigned to us.
  """
  def namespace(%Peer{} = peer) do
    case fetch(peer, :get, "/rms/v0/namespace", nil, 200) do
      {:ok, %{"namespace" => namespace}} when is_binary(namespace) -> {:ok, namespace}
      {:ok, _} -> {:error, :invalid_response}
      {:error, _} = error -> error
    end
  end

  @doc """
  Sends `POST /rms/v0/media/batch` to have the provider store the media at `urls`, which belong to the public ActivityPub object `activitypub_id`.

  Returns `{:ok, [%{url: url, id: id}]}`, the media list of the 202 answer. The `id` is always a string: an integer one (what rms_fasp sends) is read as its string, with a warning logged. An `id` of another type is returned as sent.

  `:ok` means the provider accepted the request, not that it stored anything: it fetches the object, checks it is public and downloads the files afterwards. The outcome comes from `media/2` (`status` `:ok` or `:rejected` with a reason), or from the provider's webhooks. The `url` returned is the one sent, not where the provider serves the file.
  """
  def store(%Peer{} = peer, activitypub_id, urls) when is_binary(activitypub_id) and is_list(urls) do
    body = %{
      "activitypubId" => activitypub_id,
      "urls" => urls,
      # TODO: remove once rms_fasp reads `activitypubId` as the spec does
      "activityPub" => %{"id" => activitypub_id}
    }

    case fetch(peer, :post, "/rms/v0/media/batch", body, 202) do
      {:ok, %{"media" => media}} when is_list(media) -> {:ok, Enum.map(media, &parse_stored(peer, &1))}
      {:ok, _} -> {:error, :invalid_response}
      {:error, _} = error -> error
    end
  end

  @doc """
  Sends `GET /rms/v0/media/:id`.

  Returns `{:ok, media}` (`:ok` means the lookup worked; the media's outcome is its `status`) with `id`, `activitypub_id`, `original_url` and `status`, which is `:enqueued`, `:processing`, `:rejected` or `:ok`, or the string the provider sent when it is another value. A rejected media has `reason: %{code: code, message: message}`, an `:ok` one has `content_type`, `content_length`, `content_digest`, `metadata` (as sent), `extension` and `representations` (each `%{type: type}` plus `value` and `content_types` when sent). A key the provider did not send is not in the map.
  """
  def media(%Peer{} = peer, id) when is_binary(id) do
    with {:ok, %{} = body} <- fetch(peer, :get, "/rms/v0/media/" <> URI.encode(id, &URI.char_unreserved?/1), nil, 200) do
      {:ok, parse_media(peer, body)}
    end
  end

  @doc """
  Sends `DELETE /rms/v0/media/:id`.

  `reason` is `:deleted`, `:defederated`, `:moderated` or `:other`; it is sent with the quoted `text` (and the moderation `label` after it, when given) in the `RMS-Delete-Reason` header. Returns `:ok` for the 204 answer.
  """
  def delete(%Peer{} = peer, id, reason, text, label \\ nil)
      when is_binary(id) and reason in [:deleted, :defederated, :moderated, :other] and is_binary(text) do
    path = "/rms/v0/media/" <> URI.encode(id, &URI.char_unreserved?/1)
    header = {"rms-delete-reason", delete_reason(reason, text, label)}

    case SignedRequest.request(peer, :delete, path, nil, [header]) do
      {:ok, %{status: 204}} -> :ok
      {:ok, %{status: status}} -> {:error, {:unexpected_status, status}}
      {:error, _} = error -> error
    end
  end

  @doc """
  Reads the JSON body of a webhook the provider sent us (`POST /fasp/rms/v0/hooks/create`, `reject` or `delete`), already decoded, into `{:ok, hook, media}`.

  `hook` is the atom `:create`, `:reject` or `:delete`, read from the body's `"hook"` (not from the path, which rms_fasp gets wrong for `create`); another value is kept as the string sent, as `status` is. `media` is read as `media/2` reads an answer (the same keys, the same warnings for the older ones), with `activityPubId` also read as an older key of `activitypubId`. A `delete` hook's `status` is not one of the media's (`"deleted"` in the spec's example), so it is kept as the string sent.

  Returns `{:error, :invalid_response}` for a body that is not a map with a `"hook"` string and a `"data"` map. Limits: it does not check that the provider may send the hook, nor that `status` fits the hook.
  """
  def parse_hook(%Peer{} = peer, %{"hook" => hook, "data" => %{} = data}) when is_binary(hook),
    do: {:ok, parse_hook_name(hook), parse_media(peer, data)}

  def parse_hook(%Peer{}, _body), do: {:error, :invalid_response}

  defp parse_hook_name("create"), do: :create
  defp parse_hook_name("reject"), do: :reject
  defp parse_hook_name("delete"), do: :delete
  defp parse_hook_name(other), do: other

  defp delete_reason(reason, text, label) do
    quoted = ~s("#{text |> String.replace("\\", "\\\\") |> String.replace(~s("), ~s(\\"))}")
    Enum.join([reason, quoted] ++ List.wrap(label), " ")
  end

  defp fetch(peer, method, path, body, expected_status) do
    case SignedRequest.request(peer, method, path, body) do
      {:ok, %{status: ^expected_status, body: %{} = decoded}} -> {:ok, decoded}
      {:ok, %{status: ^expected_status}} -> {:error, :invalid_response}
      {:ok, %{status: status}} -> {:error, {:unexpected_status, status}}
      {:error, _} = error -> error
    end
  end

  defp parse_features(peer, body) do
    %{
      content_security_policy_hosts: get_in(body, ["contentSecurityPolicy", "hosts"]) || [],
      content_types: body["contentTypes"] || [],
      representations: Enum.map(body["representations"] || [], &parse_feature_representation(peer, &1))
    }
  end

  defp parse_feature_representation(_peer, %{"type" => type} = representation) do
    put_present(%{type: type}, :variants, representation["variants"])
  end

  # TODO: remove once rms_fasp matches the spec (`type`, with the variants of the spec)
  defp parse_feature_representation(peer, %{"mediaType" => type}) do
    warn_older_key(peer, "mediaType")
    %{type: type}
  end

  defp parse_stored(peer, %{"url" => url, "id" => id}), do: %{url: url, id: read_id(peer, id)}

  defp read_id(_peer, id) when is_binary(id), do: id

  # TODO: remove once rms_fasp sends the id as a string, as the spec's examples do
  defp read_id(peer, id) when is_integer(id) do
    Logger.warning("RMS provider #{peer.base_url} sent the media `id` as an integer, not a string as in the spec")
    Integer.to_string(id)
  end

  defp read_id(_peer, id), do: id

  # TODO: read `reason.code` as an atom for the known codes (unknown ones kept as strings, as for `status`), and `metadata` with atom keys
  defp parse_media(peer, body) do
    %{
      id: read_id(peer, body["id"]),
      activitypub_id: activitypub_id(peer, body),
      original_url: original_url(peer, body),
      status: parse_status(body["status"])
    }
    |> put_present(:reason, parse_reason(body["reason"]))
    |> put_present(:content_type, body["contentType"])
    |> put_present(:content_length, body["contentLength"])
    |> put_present(:content_digest, body["contentDigest"])
    |> put_present(:metadata, body["metadata"])
    |> put_present(:extension, body["extension"])
    |> put_present(:representations, parse_media_representations(body["representations"]))
  end

  defp activitypub_id(_peer, %{"activitypubId" => id}), do: id

  # TODO: remove once rms_fasp's hooks match the spec (`activitypubId`)
  defp activitypub_id(peer, %{"activityPubId" => id}) do
    warn_older_key(peer, "activityPubId")
    id
  end

  # TODO: remove once rms_fasp matches the spec (`activitypubId`)
  defp activitypub_id(peer, %{"activityPub" => %{"id" => id}}) do
    warn_older_key(peer, "activityPub.id")
    id
  end

  defp activitypub_id(_peer, _body), do: nil

  defp original_url(_peer, %{"originalUrl" => url}), do: url

  # TODO: remove once rms_fasp matches the spec (`originalUrl`)
  defp original_url(peer, %{"originalURL" => url}) do
    warn_older_key(peer, "originalURL")
    url
  end

  defp original_url(_peer, _body), do: nil

  # the spec does not list the values yet: an unknown one is kept as sent
  defp parse_status("enqueued"), do: :enqueued
  defp parse_status("processing"), do: :processing
  defp parse_status("rejected"), do: :rejected
  defp parse_status("ok"), do: :ok
  defp parse_status(other), do: other

  defp parse_reason(%{} = reason), do: %{code: reason["code"], message: reason["message"]}
  defp parse_reason(_), do: nil

  defp parse_media_representations(representations) when is_list(representations) do
    Enum.map(representations, fn representation ->
      %{type: representation["type"]}
      |> put_present(:value, representation["value"])
      |> put_present(:content_types, representation["contentTypes"])
    end)
  end

  defp parse_media_representations(_), do: nil

  defp put_present(map, _key, nil), do: map
  defp put_present(map, key, value), do: Map.put(map, key, value)

  defp warn_older_key(peer, key) do
    Logger.warning("RMS provider #{peer.base_url} sent the older key #{inspect(key)}, which is not in the spec")
  end
end

# SPDX-License-Identifier: LGPL-3.0-only

defmodule Fasp.Media.ClientTest do
  # captures the log, and Tesla.Mock is per process
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog
  import Fasp.SignedResponse
  alias Fasp.{Keys, Peer}
  alias Fasp.Media.Client

  @base "https://fasp.example.com/fasp"
  @id "abcd1234"
  @ap_id "https://example.org/~alice/note/233"
  @original_url "https://example.com/note/233/attachment-1.png"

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

  # answers every request with `status` and `body` (a map, as the provider would send it), and sends the request to the test
  defp respond(fasp_key, status, body) do
    test = self()

    Tesla.Mock.mock(fn env ->
      send(test, {:request, env})
      signed_response(status, Jason.encode!(body), fasp_key)
    end)
  end

  # the spec's examples (features, batch, media in each status)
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

  defp spec_media(extra) do
    Map.merge(
      %{"id" => @id, "activitypubId" => @ap_id, "originalUrl" => @original_url},
      extra
    )
  end

  defp spec_media_ok do
    spec_media(%{
      "status" => "ok",
      "contentType" => "image/png",
      "contentLength" => 1000,
      "contentDigest" => "sha-256=:bMGjiT1wkArOzyB9ReAdpW51FV4mHlQygPXGp+TtzG4=:",
      "metadata" => %{"height" => 400, "width" => 400},
      "extension" => ".png",
      "representations" => [
        %{"type" => "blurhash", "value" => "LGF5]+Yk^6#M@-5c,1J5@[or[Q6.", "contentTypes" => ["text/plain"]},
        %{"type" => "image", "contentTypes" => ["image/png", "image/jpeg", "image/webp"]}
      ]
    })
  end

  # the JSON of rms_fasp at f1d102e, copied from app/controllers/fasp/rms/v0/features_controller.rb
  defp rms_fasp_features do
    %{
      "contentSecurityPolicy" => %{"hosts" => ["https://fasp.example"]},
      "contentTypes" => ["image/gif", "image/jpeg", "image/jxl", "image/png", "image/webp"],
      "representations" => [%{"type" => "image"}]
    }
  end

  # the JSON of rms_fasp at 0479a3f (an older draft's `mediaType`), copied from app/controllers/fasp/rms/v0/
  defp older_rms_fasp_features do
    %{
      "contentSecurityPolicy" => %{"hosts" => ["https://fasp.example", "https://fasp-example.com"]},
      "contentTypes" => ["image/png", "image/webp", "image/jpeg", "image/gifv"],
      "representations" => [
        %{
          "mediaType" => "image",
          "variants" => [
            %{
              "type" => "dynamic",
              "definition" => "/d/:width/:height.:ext",
              "args" => %{"width" => "integer", "height" => "integer", "ext" => "string"}
            }
          ]
        }
      ]
    }
  end

  # storage_request.rb: `shared_response_base` merged with `response_object_success` or `response_object_rejected`
  defp rms_fasp_media(extra) do
    Map.merge(
      %{
        "id" => @id,
        "activitypubId" => @ap_id,
        "originalUrl" => @original_url
      },
      extra
    )
  end

  defp rms_fasp_media_ok do
    rms_fasp_media(%{
      "status" => "ok",
      "contentType" => "image/png",
      "contentLength" => 1000,
      "contentDigest" => "sha-256=:bMGjiT1wkArOzyB9ReAdpW51FV4mHlQygPXGp+TtzG4=:",
      "metadata" => %{"height" => 400, "width" => 400},
      "extension" => ".png",
      "representations" => []
    })
  end

  @features %{
    content_security_policy_hosts: ["https://fasp.example", "https://fasp-example.com"],
    content_types: ["image/png", "image/webp", "image/jpeg", "image/gifv"],
    representations: [%{type: "placeholder", variants: ["blurhash"]}, %{type: "image"}]
  }

  describe "features/1" do
    test "reads the spec's example, with a signed GET to the right path", %{peer: peer, fasp_key: key} do
      respond(key, 200, spec_features())

      log = capture_log(fn -> assert {:ok, @features} = Client.features(peer) end)

      assert_received {:request, env}
      assert env.method == :get
      assert env.url == @base <> "/rms/v0/features"
      assert signed?(env)
      refute log =~ "older"
    end

    test "reads rms_fasp's answer, with no warning", %{peer: peer, fasp_key: key} do
      respond(key, 200, rms_fasp_features())

      log =
        capture_log(fn ->
          assert {:ok, features} = Client.features(peer)
          assert features.representations == [%{type: "image"}]
          assert "image/jxl" in features.content_types
          assert features.content_security_policy_hosts == ["https://fasp.example"]
        end)

      assert log == ""
    end

    test "a representation with the older draft's `mediaType` and no `type` is not read", %{
      peer: peer,
      fasp_key: key
    } do
      respond(key, 200, older_rms_fasp_features())

      log =
        capture_log(fn ->
          assert {:ok, features} = Client.features(peer)
          assert features.representations == []
          assert features.content_types == @features.content_types
          assert features.content_security_policy_hosts == @features.content_security_policy_hosts
        end)

      refute log =~ "older key"
    end

    test "an unexpected status is an error", %{peer: peer, fasp_key: key} do
      respond(key, 500, %{})
      assert {:error, {:unexpected_status, 500}} = Client.features(peer)
    end

    test "a body that is not an object is an error", %{peer: peer, fasp_key: key} do
      respond(key, 200, [])
      assert {:error, :invalid_response} = Client.features(peer)
    end

    test "a transport error is returned as is", %{peer: peer} do
      Tesla.Mock.mock(fn _ -> {:error, :timeout} end)
      assert {:error, :timeout} = Client.features(peer)
    end
  end

  describe "namespace/1" do
    test "reads the namespace, with a signed GET to the right path", %{peer: peer, fasp_key: key} do
      respond(key, 200, %{"namespace" => "staging-myservice-com"})

      assert {:ok, "staging-myservice-com"} = Client.namespace(peer)

      assert_received {:request, env}
      assert env.method == :get
      assert env.url == @base <> "/rms/v0/namespace"
      assert signed?(env)
    end

    test "a body with no namespace is an error", %{peer: peer, fasp_key: key} do
      respond(key, 200, %{})
      assert {:error, :invalid_response} = Client.namespace(peer)
    end
  end

  describe "store/3" do
    @urls [
      "https://example.com/note/233/attachment-1.png",
      "https://example.com/note/233/attachment-2.png"
    ]

    test "posts the batch and returns the media list of the 202", %{peer: peer, fasp_key: key} do
      respond(key, 202, %{
        "media" => [
          %{"url" => Enum.at(@urls, 0), "id" => "abcd1234"},
          %{"url" => Enum.at(@urls, 1), "id" => "abcd1235"}
        ]
      })

      log =
        capture_log(fn ->
          assert {:ok,
                  [
                    %{url: "https://example.com/note/233/attachment-1.png", id: "abcd1234"},
                    %{url: "https://example.com/note/233/attachment-2.png", id: "abcd1235"}
                  ]} = Client.store(peer, @ap_id, @urls)
        end)

      assert_received {:request, env}
      assert env.method == :post
      assert env.url == @base <> "/rms/v0/media/batch"
      assert signed?(env)

      body = Jason.decode!(env.body)
      assert body["activitypubId"] == @ap_id
      assert body["urls"] == @urls
      # only the spec's key, not the older draft's `activityPub.id`
      refute Map.has_key?(body, "activityPub")
      assert log == ""
    end

    test "reads an integer id as its string, and logs a warning naming the key and the provider", %{
      peer: peer,
      fasp_key: key
    } do
      respond(key, 202, %{
        "media" => [
          %{"url" => Enum.at(@urls, 0), "id" => 7},
          %{"url" => Enum.at(@urls, 1), "id" => 8}
        ]
      })

      log =
        capture_log(fn ->
          assert {:ok, [%{id: "7"}, %{id: "8"}]} = Client.store(peer, @ap_id, @urls)
        end)

      assert log =~ ~s(id)
      assert log =~ "integer"
      assert log =~ @base
    end

    test "a 422 is an error", %{peer: peer, fasp_key: key} do
      respond(key, 422, %{})
      assert {:error, {:unexpected_status, 422}} = Client.store(peer, @ap_id, @urls)
    end

    test "a 202 with no media list is an error", %{peer: peer, fasp_key: key} do
      respond(key, 202, %{})
      assert {:error, :invalid_response} = Client.store(peer, @ap_id, @urls)
    end
  end

  describe "delete/5" do
    # a 204 has no body: the provider signs the empty one
    defp respond_no_content(fasp_key) do
      test = self()

      Tesla.Mock.mock(fn env ->
        send(test, {:request, env})
        signed_response(204, "", fasp_key)
      end)
    end

    test "sends DELETE with the reason header, quoted as the spec's example, and 204 gives :ok", %{peer: peer, fasp_key: fasp_key} do
      respond_no_content(fasp_key)

      assert :ok = Client.delete(peer, @id, :deleted, "Deleted from origin")

      assert_received {:request, env}
      assert env.method == :delete
      assert env.url == @base <> "/rms/v0/media/" <> @id
      assert Tesla.get_header(env, "rms-delete-reason") == ~s(deleted "Deleted from origin")
      assert signed?(env)
    end

    test "the reason header is covered by the signature", %{peer: peer, fasp_key: fasp_key} do
      respond_no_content(fasp_key)

      assert :ok = Client.delete(peer, @id, :deleted, "Deleted from origin")

      assert_received {:request, env}
      assert Tesla.get_header(env, "signature-input") =~ ~s[("@method" "@target-uri" "content-digest" "rms-delete-reason")]
    end

    test "a moderated reason with a label puts the label last", %{peer: peer, fasp_key: fasp_key} do
      respond_no_content(fasp_key)

      assert :ok = Client.delete(peer, @id, :moderated, "Taken down", "spam")

      assert_received {:request, env}
      assert Tesla.get_header(env, "rms-delete-reason") == ~s(moderated "Taken down" spam)
    end

    test "each reason is sent as its code, without a label by default", %{peer: peer, fasp_key: fasp_key} do
      for reason <- [:deleted, :defederated, :moderated, :other] do
        respond_no_content(fasp_key)
        assert :ok = Client.delete(peer, @id, reason, "why")
        assert_received {:request, env}
        assert Tesla.get_header(env, "rms-delete-reason") == ~s(#{reason} "why")
      end
    end

    test "quotes and backslashes in the text are escaped", %{peer: peer, fasp_key: fasp_key} do
      respond_no_content(fasp_key)

      assert :ok = Client.delete(peer, @id, :other, ~s(say "hi" \\ bye))

      assert_received {:request, env}
      assert Tesla.get_header(env, "rms-delete-reason") == ~S(other "say \"hi\" \\ bye")
    end

    test "another status is an error", %{peer: peer, fasp_key: fasp_key} do
      respond(fasp_key, 404, %{"error" => "not found"})

      assert {:error, {:unexpected_status, 404}} = Client.delete(peer, @id, :deleted, "gone")
    end
  end

  describe "media/2" do
    test "reads each status of the spec's examples, with a signed GET to the right path", %{
      peer: peer,
      fasp_key: key
    } do
      base = %{
        id: @id,
        activitypub_id: @ap_id,
        original_url: @original_url
      }

      log =
        capture_log(fn ->
          respond(key, 200, spec_media(%{"status" => "enqueued"}))
          assert {:ok, enqueued} = Client.media(peer, @id)
          assert enqueued == Map.put(base, :status, :enqueued)

          assert_received {:request, env}
          assert env.method == :get
          assert env.url == @base <> "/rms/v0/media/" <> @id
          assert signed?(env)

          respond(key, 200, spec_media(%{"status" => "processing"}))
          assert {:ok, processing} = Client.media(peer, @id)
          assert processing == Map.put(base, :status, :processing)

          respond(
            key,
            200,
            spec_media(%{"status" => "rejected", "reason" => %{"code" => "private", "message" => "Private object"}})
          )

          assert {:ok, rejected} = Client.media(peer, @id)
          assert rejected == Map.merge(base, %{status: :rejected, reason: %{code: "private", message: "Private object"}})

          respond(key, 200, spec_media_ok())
          assert {:ok, ok} = Client.media(peer, @id)
          assert ok == ok_parsed()
        end)

      assert log == ""
    end

    test "an unknown status is kept as a string", %{peer: peer, fasp_key: key} do
      respond(key, 200, spec_media(%{"status" => "quarantined"}))
      assert {:ok, %{status: "quarantined", id: @id}} = Client.media(peer, @id)
    end

    test "reads rms_fasp's answer, with no warning", %{peer: peer, fasp_key: key} do
      respond(key, 200, rms_fasp_media_ok())

      log =
        capture_log(fn ->
          assert {:ok, parsed} = Client.media(peer, @id)
          assert parsed == ok_parsed_older()
          assert parsed.activitypub_id == @ap_id
          assert parsed.original_url == @original_url
        end)

      assert log == ""
    end

    test "reads an integer id as its string, and logs a warning naming the key and the provider", %{
      peer: peer,
      fasp_key: key
    } do
      respond(key, 200, Map.put(spec_media_ok(), "id", 7))

      log =
        capture_log(fn ->
          assert {:ok, %{id: "7"}} = Client.media(peer, "7")
        end)

      assert log =~ "integer"
      assert log =~ @base
    end

    test "a string id logs no warning", %{peer: peer, fasp_key: key} do
      respond(key, 200, spec_media_ok())

      log =
        capture_log(fn ->
          assert {:ok, %{id: @id}} = Client.media(peer, @id)
        end)

      refute log =~ "integer"
    end

    test "an older-key rejected media reads as the spec's", %{peer: peer, fasp_key: key} do
      respond(
        key,
        200,
        rms_fasp_media(%{"status" => "rejected", "reason" => %{"code" => "private", "message" => "Private object"}})
      )

      capture_log(fn ->
        assert {:ok,
                %{
                  status: :rejected,
                  activitypub_id: @ap_id,
                  original_url: @original_url,
                  reason: %{code: "private", message: "Private object"}
                }} = Client.media(peer, @id)
      end)
    end

    test "the older drafts' keys are not read", %{peer: peer, fasp_key: key} do
      respond(
        key,
        200,
        %{"status" => "processing"}
        |> spec_media()
        |> Map.drop(["activitypubId", "originalUrl"])
        |> Map.merge(%{
          "activityPub" => %{"id" => "https://other.example/1"},
          "activityPubId" => "https://other.example/1",
          "originalURL" => "https://other.example/1.png"
        })
      )

      assert {:ok, %{activitypub_id: nil, original_url: nil, status: :processing}} = Client.media(peer, @id)
    end

    test "a 404 is an error", %{peer: peer, fasp_key: key} do
      respond(key, 404, %{})
      assert {:error, {:unexpected_status, 404}} = Client.media(peer, @id)
    end
  end

  describe "parse_hook/2" do
    test "reads the spec's create example", %{peer: peer} do
      body = %{"hook" => "create", "data" => spec_media_ok()}

      log = capture_log(fn -> assert {:ok, :create, ok_parsed()} == Client.parse_hook(peer, body) end)
      assert log == ""
    end

    test "reads the spec's reject example", %{peer: peer} do
      body = %{
        "hook" => "reject",
        "data" =>
          spec_media(%{"status" => "rejected", "reason" => %{"code" => "private", "message" => "Private object"}})
      }

      assert {:ok, :reject,
              %{
                id: @id,
                activitypub_id: @ap_id,
                original_url: @original_url,
                status: :rejected,
                reason: %{code: "private", message: "Private object"}
              }} = Client.parse_hook(peer, body)
    end

    test "reads rms_fasp's hook (an integer id), and logs a warning naming the key and the provider",
         %{peer: peer} do
      body = %{
        "hook" => "reject",
        "data" => %{
          "id" => 7,
          "activitypubId" => @ap_id,
          "originalUrl" => @original_url,
          "status" => "rejected",
          "reason" => %{"code" => "private", "message" => "Private object"}
        }
      }

      log =
        capture_log(fn ->
          assert {:ok, :reject, %{id: "7", activitypub_id: @ap_id, original_url: @original_url, status: :rejected}} =
                   Client.parse_hook(peer, body)
        end)

      refute log =~ "older key"
      assert log =~ "integer"
      assert log =~ @base
    end

    test "reads the delete example, whose status is not one of the media's", %{peer: peer} do
      body = %{
        "hook" => "delete",
        "data" =>
          spec_media(%{"status" => "deleted", "reason" => %{"code" => "deleted", "message" => "Deleted from origin"}})
      }

      assert {:ok, :delete, %{id: @id, status: "deleted", reason: %{code: "deleted"}}} = Client.parse_hook(peer, body)
    end

    test "an unknown hook is kept as the string sent", %{peer: peer} do
      body = %{"hook" => "archive", "data" => spec_media(%{"status" => "ok"})}
      assert {:ok, "archive", %{id: @id}} = Client.parse_hook(peer, body)
    end

    test "a body with no hook, or no data, is an error", %{peer: peer} do
      assert {:error, :invalid_response} = Client.parse_hook(peer, %{"data" => spec_media(%{})})
      assert {:error, :invalid_response} = Client.parse_hook(peer, %{"hook" => "create"})
      assert {:error, :invalid_response} = Client.parse_hook(peer, %{"hook" => "create", "data" => "x"})
      assert {:error, :invalid_response} = Client.parse_hook(peer, "x")
    end
  end

  defp ok_parsed do
    %{
      id: @id,
      activitypub_id: @ap_id,
      original_url: @original_url,
      status: :ok,
      content_type: "image/png",
      content_length: 1000,
      content_digest: "sha-256=:bMGjiT1wkArOzyB9ReAdpW51FV4mHlQygPXGp+TtzG4=:",
      metadata: %{"height" => 400, "width" => 400},
      extension: ".png",
      representations: [
        %{type: "blurhash", value: "LGF5]+Yk^6#M@-5c,1J5@[or[Q6.", content_types: ["text/plain"]},
        %{type: "image", content_types: ["image/png", "image/jpeg", "image/webp"]}
      ]
    }
  end

  # the same, with the provider's empty representations list
  defp ok_parsed_older, do: %{ok_parsed() | representations: []}

  # the request carries the digest and a signature over method, target URI and digest, with our id as keyid
  defp signed?(env) do
    Tesla.get_header(env, "content-digest") =~ "sha-256=:" and
      Tesla.get_header(env, "signature-input") =~ ~s(keyid="srv-1") and
      Tesla.get_header(env, "signature-input") =~ ~s("@method" "@target-uri" "content-digest") and
      is_binary(Tesla.get_header(env, "signature"))
  end
end

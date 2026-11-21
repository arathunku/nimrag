defmodule Nimrag.Personal.AuthTest do
  use ExUnit.Case, async: true

  import Nimrag.ApiHelper

  alias Nimrag.Personal.Auth
  alias Nimrag.Personal.Token

  defp stub_token_endpoint(test_pid, jwt) do
    Req.Test.stub(Nimrag.Api, fn conn ->
      send(test_pid, {:token_request, conn})
      Req.Test.text(conn, jwt <> "\n")
    end)
  end

  describe "obtain_token/1" do
    test "posts the API key and parses the JWT body" do
      jwt = jwt(exp_in(7200))
      stub_token_endpoint(self(), jwt)

      assert {:ok, %Token{access_token: ^jwt}} = Auth.obtain_token(client(token: nil))

      assert_received {:token_request, conn}
      assert conn.method == "POST"
      assert conn.host == "personal.connectapi.garmin.com"
      assert conn.request_path == "/personalapitoken-service/personal-api/personal-api-key/token"
      assert Plug.Conn.get_req_header(conn, "authorization") == ["ApiKey test-api-key"]
      assert Plug.Conn.get_req_header(conn, "accept") == ["*/*"]
    end

    test "returns the response on a non-2xx status" do
      Req.Test.stub(Nimrag.Api, &Plug.Conn.send_resp(&1, 401, "nope"))

      assert {:error, %Req.Response{status: 401}} = Auth.obtain_token(client(token: nil))
    end

    test "does not follow a redirect" do
      test_pid = self()

      Req.Test.stub(Nimrag.Api, fn
        %{request_path: "/elsewhere"} = conn ->
          send(test_pid, {:followed, Plug.Conn.get_req_header(conn, "authorization")})
          Req.Test.text(conn, jwt(exp_in(7200)))

        conn ->
          conn
          |> Plug.Conn.put_resp_header("location", "/elsewhere")
          |> Plug.Conn.send_resp(302, "")
      end)

      assert {:error, %Req.Response{status: 302}} = Auth.obtain_token(client(token: nil))
      refute_received {:followed, _}
    end

    test "rejects a body that is not a JWT" do
      stub_token_endpoint(self(), "not a jwt")

      assert {:error, :invalid_jwt} = Auth.obtain_token(client(token: nil))
    end

    test "returns transport errors" do
      Req.Test.stub(Nimrag.Api, &Req.Test.transport_error(&1, :econnrefused))

      assert {:error, %Req.TransportError{reason: :econnrefused}} =
               Auth.obtain_token(client(token: nil))
    end
  end

  describe "ensure_token/1" do
    test "keeps a token with more than 1h left, sending no request" do
      stub_token_endpoint(self(), jwt(exp_in(7200)))
      client = client()

      assert {:ok, ^client} = Auth.ensure_token(client)
      refute_received {:token_request, _}
    end

    test "refreshes a token within 1h of expiry" do
      new_jwt = jwt(exp_in(7200))
      stub_token_endpoint(self(), new_jwt)

      assert {:ok, %{token: %Token{access_token: ^new_jwt}}} =
               Auth.ensure_token(client(token: token(1800)))

      assert_received {:token_request, _}
      refute_received {:token_request, _}
    end

    test "refreshes a token with 3601s left and keeps one with 3605s left" do
      new_jwt = jwt(exp_in(7200))
      stub_token_endpoint(self(), new_jwt)

      assert {:ok, %{token: %Token{access_token: ^new_jwt}}} =
               Auth.ensure_token(client(token: token(3601)))

      assert_received {:token_request, _}

      kept = client(token: token(3605))
      assert {:ok, ^kept} = Auth.ensure_token(kept)
      refute_received {:token_request, _}
    end

    test "obtains a token when there is none" do
      new_jwt = jwt(exp_in(7200))
      stub_token_endpoint(self(), new_jwt)

      assert {:ok, %{token: %Token{access_token: ^new_jwt}}} =
               Auth.ensure_token(client(token: nil))
    end

    test "propagates a failed refresh" do
      Req.Test.stub(Nimrag.Api, &Plug.Conn.send_resp(&1, 401, "nope"))

      assert {:error, %Req.Response{status: 401}} = Auth.ensure_token(client(token: token(10)))
    end
  end
end

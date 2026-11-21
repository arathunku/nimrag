defmodule Nimrag.ApiTest do
  use ExUnit.Case, async: true

  import Nimrag.ApiHelper

  alias Nimrag.Api
  alias Nimrag.Personal.Client
  alias Nimrag.Personal.Token

  @token_path "/personalapitoken-service/personal-api/personal-api-key/token"

  describe "get/2" do
    test "sends the bearer token and returns the client" do
      Req.Test.stub(Api, fn conn ->
        send(self(), {:request, conn})
        Req.Test.json(conn, %{"ok" => true})
      end)

      client = client()

      assert {:ok, %Req.Response{body: %{"ok" => true}}, ^client} =
               Api.get(client, url: "/some/path")

      assert_received {:request, conn}

      assert Plug.Conn.get_req_header(conn, "authorization") == [
               "Bearer #{client.token.access_token}"
             ]
    end

    test "refreshes a token near expiry first and returns the refreshed client" do
      new_jwt = jwt(exp_in(7200))
      test_pid = self()

      stub_api(&Req.Test.text(&1, new_jwt), fn conn ->
        send(test_pid, {:authorization, Plug.Conn.get_req_header(conn, "authorization")})
        Req.Test.json(conn, %{})
      end)

      assert {:ok, _resp, %{token: %Token{access_token: ^new_jwt}}} =
               Api.get(client(token: token(600)), url: "/some/path")

      assert received_count(:token_request) == 1
      assert_received {:authorization, ["Bearer " <> ^new_jwt]}
    end

    test "returns the response on a non-2xx status" do
      Req.Test.stub(Api, &Plug.Conn.send_resp(&1, 404, "missing"))

      assert {:error, %Req.Response{status: 404}} = Api.get(client(), url: "/some/path")
    end

    test "after an error response, the response holds the client with the refreshed token" do
      new_jwt = jwt(exp_in(7200))

      stub_api(&Req.Test.text(&1, new_jwt), &Plug.Conn.send_resp(&1, 404, "missing"))

      assert {:error, %Req.Response{status: 404} = resp} =
               Api.get(client(token: nil), url: "/some/path")

      assert %Client{token: %Token{access_token: ^new_jwt}} = resp.private.client
    end

    test "a transport error on the API request is returned as the exception" do
      Req.Test.stub(Api, &Req.Test.transport_error(&1, :econnrefused))

      client = client(req_options: retrying_req_options())

      assert {:error, %Req.TransportError{reason: :econnrefused}} =
               Api.get(client, url: "/some/path")
    end

    test "clients with different API keys have separate rate limit buckets" do
      suffix = System.unique_integer([:positive])
      rate_limit = [scale_ms: 60_000, limit: 1]
      client_a = client(api_key: "bucket-a-#{suffix}", rate_limit: rate_limit)
      client_b = client(api_key: "bucket-b-#{suffix}", rate_limit: rate_limit)

      Req.Test.stub(Api, &Req.Test.json(&1, %{}))

      assert {:ok, _resp, _client} = Api.get(client_a, url: "/x")
      assert {:error, %Nimrag.Error{reason: {:rate_limited, _}}} = Api.get(client_a, url: "/x")
      assert {:ok, _resp, _client} = Api.get(client_b, url: "/x")
    end

    test "returns an error when the token can't be refreshed, sending no API request" do
      stub_api(&Plug.Conn.send_resp(&1, 401, "nope"), &Req.Test.json(&1, %{}))

      assert {:error, %Nimrag.Error{reason: {:token, %Req.Response{status: 401}}}} =
               Api.get(client(token: nil), url: "/some/path")

      assert received_count(:api_request) == 0
    end

    test "refuses a request to another host, sending nothing" do
      Req.Test.stub(Api, fn conn ->
        send(self(), :request_sent)
        Req.Test.json(conn, %{})
      end)

      for {url, host} <- [
            {"https://evil.test/some/path", "evil.test"},
            {"http://personal.connectapi.garmin.com/some/path", "personal.connectapi.garmin.com"},
            {"https://personal.connectapi.garmin.com:8443/some/path",
             "personal.connectapi.garmin.com"},
            {"http://personal.connectapi.garmin.com:443/some/path",
             "personal.connectapi.garmin.com"}
          ] do
        assert {:error, %Nimrag.Error{reason: {:invalid_host, ^host}}} =
                 Api.get(client(), url: url)
      end

      refute_received :request_sent
    end

    test "a retry does not exchange the API key again, even for a token with under 1h left" do
      attempts = :counters.new(1, [])
      short_jwt = jwt(exp_in(1800))

      stub_api(&Req.Test.text(&1, short_jwt), fn conn ->
        :counters.add(attempts, 1, 1)

        if :counters.get(attempts, 1) < 3 do
          Plug.Conn.send_resp(conn, 503, "busy")
        else
          Req.Test.json(conn, %{})
        end
      end)

      client = client(token: nil, req_options: retrying_req_options())

      assert {:ok, _resp, %{token: %Token{access_token: ^short_jwt}}} =
               Api.get(client, url: "/some/path")

      assert received_count(:token_request) == 1
      assert received_count(:api_request) == 3
    end

    test "a retry counts against the rate limit" do
      api_key = "retry-limit-test-#{System.unique_integer([:positive])}"
      counter = :counters.new(1, [])

      Req.Test.stub(Api, fn conn ->
        :counters.add(counter, 1, 1)
        Plug.Conn.send_resp(conn, 503, "busy")
      end)

      client =
        client(
          api_key: api_key,
          rate_limit: [scale_ms: 60_000, limit: 2],
          req_options: retrying_req_options()
        )

      assert {:error, %Nimrag.Error{reason: {:rate_limited, retry_after_ms}}} =
               Api.get(client, url: "/some/path")

      assert retry_after_ms in 1..60_000
      assert :counters.get(counter, 1) == 2
    end

    test "a retry denied by the rate limit returns the client with the token exchanged before" do
      new_jwt = jwt(exp_in(7200))

      stub_api(&Req.Test.text(&1, new_jwt), &Plug.Conn.send_resp(&1, 503, "busy"))

      client =
        client(
          token: nil,
          api_key: "retry-client-test-#{System.unique_integer([:positive])}",
          rate_limit: [scale_ms: 60_000, limit: 1],
          req_options: retrying_req_options()
        )

      assert {:error, %Nimrag.Error{reason: {:rate_limited, _}, client: error_client}} =
               Api.get(client, url: "/some/path")

      assert %Client{token: %Token{access_token: ^new_jwt}} = error_client
    end

    test "an error before the request returns the client it was called with" do
      client = client(token: nil, api_key: "other-host-#{System.unique_integer([:positive])}")

      assert {:error, %Nimrag.Error{reason: {:invalid_host, _}, client: ^client}} =
               Api.get(client, url: "https://evil.test/x")

      Req.Test.stub(Api, &Plug.Conn.send_resp(&1, 401, "nope"))

      assert {:error, %Nimrag.Error{reason: {:token, _}, client: ^client}} =
               Api.get(client, url: "/x")
    end

    test "a 401 is not retried and exchanges no new token" do
      stub_api(&Req.Test.text(&1, jwt(exp_in(7200))), &Plug.Conn.send_resp(&1, 401, "expired"))

      client = client(token: nil, req_options: retrying_req_options())

      assert {:error, %Req.Response{status: 401}} = Api.get(client, url: "/some/path")
      assert received_count(:token_request) == 1
      assert received_count(:api_request) == 1
    end

    test "reports why the token refresh failed on a transport error" do
      Req.Test.stub(Api, &Req.Test.transport_error(&1, :econnrefused))

      assert {:error, %Nimrag.Error{reason: {:token, error}}} =
               Api.get(client(token: nil), url: "/some/path")

      assert %Req.TransportError{reason: :econnrefused} = error
    end

    test "reports a token endpoint body that is not a JWT" do
      Req.Test.stub(Api, &Req.Test.text(&1, "not a jwt"))

      assert {:error, %Nimrag.Error{reason: {:token, :invalid_jwt}}} =
               Api.get(client(token: nil), url: "/some/path")
    end

    test "a denied rate limit sends no token request, even with a token to refresh" do
      api_key = "order-test-#{System.unique_integer([:positive])}"
      rate_limit = [scale_ms: 60_000, limit: 1]

      stub_api(&Req.Test.text(&1, jwt(exp_in(7200))), &Req.Test.json(&1, %{}))

      assert {:ok, _resp, _client} =
               Api.get(client(api_key: api_key, rate_limit: rate_limit), url: "/x")

      assert {:error, %Nimrag.Error{reason: {:rate_limited, _retry_after_ms}}} =
               Api.get(client(api_key: api_key, rate_limit: rate_limit, token: token(600)),
                 url: "/x"
               )

      assert received_count(:token_request) == 0
    end
  end

  defmodule Dto do
    @moduledoc false
    use Nimrag.Api.Data

    defstruct [:a]

    def schematic, do: schema(__MODULE__, %{{"a", :a} => int()})
  end

  describe "response_as_data/2" do
    test "decodes a map body" do
      resp = %Req.Response{status: 200, body: %{"a" => 1}}

      assert {:ok, %Dto{a: 1}, :client} = Api.response_as_data({:ok, resp, :client}, Dto)
    end

    test "decodes a list body" do
      resp = %Req.Response{status: 200, body: [%{"a" => 1}, %{"a" => 2}]}

      assert {:ok, [%Dto{a: 1}, %Dto{a: 2}], :client} =
               Api.response_as_data({:ok, resp, :client}, Dto)
    end

    test "returns the first invalid element of a list body" do
      resp = %Req.Response{status: 200, body: [%{"a" => 1}, %{"a" => "x"}]}

      assert {:error,
              %Nimrag.Error{
                reason: {:invalid_response, _, %{"a" => "x"}},
                client: :client
              }} = Api.response_as_data({:ok, resp, :client}, Dto)
    end

    test "a 204 has no data" do
      resp = %Req.Response{status: 204, body: ""}

      assert {:ok, nil, :client} = Api.response_as_data({:ok, resp, :client}, Dto)
    end

    test "any other 2xx is an error" do
      resp = %Req.Response{status: 202, body: %{"a" => 1}}

      assert {:error, ^resp} = Api.response_as_data({:ok, resp, :client}, Dto)
    end

    test "passes errors through" do
      assert {:error, :boom} = Api.response_as_data({:error, :boom}, Dto)
    end

    test "a 200 with a body that is neither an object nor a list is an invalid response" do
      for body <- ["", "text", 42, nil] do
        resp = %Req.Response{status: 200, body: body}

        assert {:error, %Nimrag.Error{reason: {:unexpected_body, ^body}, client: :client}} =
                 Api.response_as_data({:ok, resp, :client}, Dto)
      end
    end
  end

  describe "query/2" do
    @mapping [start_date: "startDate", sport: "sport", limit: "limit"]

    test "renames keys to their spec names and omits nil values and empty lists" do
      assert [{"limit", 5}, {"startDate", 1}] =
               Api.query([sport: nil, limit: 5, start_date: 1, sport: []], @mapping)
    end

    test "raises on an unknown key" do
      assert_raise ArgumentError, ~r/:nope/, fn -> Api.query([nope: 1], @mapping) end
    end

    test "converts a Date to ISO8601" do
      assert [{"startDate", "2024-04-01"}] = Api.query([start_date: ~D[2024-04-01]], @mapping)
    end

    test "lists reach the server as repeated keys" do
      Req.Test.stub(Api, fn conn ->
        Plug.Conn.send_resp(conn, 200, conn.query_string)
      end)

      params = Api.query([sport: ["A", "B"], start_date: ~D[2024-04-01]], @mapping)

      assert {:ok, %{body: "sport=A&sport=B&startDate=2024-04-01"}, _client} =
               Api.get(client(), url: "/x", params: params)
    end
  end

  describe "path_value/1" do
    test "formats a date, a string and an integer" do
      assert Api.path_value(~D[2024-04-01]) == "2024-04-01"
      assert Api.path_value("abc") == "abc"
      assert Api.path_value(42) == "42"
    end
  end

  defp retrying_req_options do
    [plug: {Req.Test, Api}, retry_delay: fn _ -> 0 end, retry_log_level: false]
  end

  # Stubs the token endpoint with `token_fun` and every other path with `api_fun`. Each request
  # sends `:token_request` or `:api_request` to the test process.
  defp stub_api(token_fun, api_fun) do
    test_pid = self()

    Req.Test.stub(Api, fn
      %{request_path: @token_path} = conn ->
        send(test_pid, :token_request)
        token_fun.(conn)

      conn ->
        send(test_pid, :api_request)
        api_fun.(conn)
    end)
  end

  defp received_count(message, count \\ 0) do
    receive do
      ^message -> received_count(message, count + 1)
    after
      0 -> count
    end
  end
end

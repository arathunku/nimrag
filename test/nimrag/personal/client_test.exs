defmodule Nimrag.Personal.ClientTest do
  use ExUnit.Case, async: true

  import Nimrag.ApiHelper

  alias Nimrag.Personal.Client

  describe "new/1" do
    test "defaults" do
      client = Client.new(api_key: "k")

      assert client.domain == "garmin.com"
      assert client.token == nil
      assert client.rate_limit == [scale_ms: 30_000, limit: 60]
      assert client.req.options.base_url == "https://personal.connectapi.garmin.com"
    end

    test "uses the domain and the req options" do
      client = Client.new(api_key: "k", domain: "garmin.cn", req_options: [receive_timeout: 5])

      assert client.req.options.base_url == "https://personal.connectapi.garmin.cn"
      assert client.req.options.receive_timeout == 5
    end

    test "raises on a base URL in the req options, which come from the domain" do
      assert_raise ArgumentError, ~r/:domain/, fn ->
        Client.new(api_key: "k", req_options: [base_url: "https://evil.test"])
      end
    end

    test "rate limit can be disabled and a token set" do
      token = token(3600)
      client = Client.new(api_key: "k", rate_limit: false, token: token)

      assert client.rate_limit == false
      assert client.token == token
    end

    test "rate limit keys can come in any order and are normalized" do
      client = Client.new(api_key: "k", rate_limit: [limit: 5, scale_ms: 1000])

      assert client.rate_limit == [scale_ms: 1000, limit: 5]
    end

    test "raises on a malformed rate limit" do
      for rate_limit <- [
            true,
            nil,
            60,
            [scale_ms: 1000],
            [limit: 5],
            [scale_ms: 1000, limit: 5, extra: 1],
            [scale_ms: 1000, limit: 5, limit: 6],
            [scale_ms: 0, limit: 5],
            [scale_ms: 1000, limit: -1],
            [scale_ms: 1000, limit: 1.5],
            [scale_ms: "1000", limit: 5],
            [{"scale_ms", 1000}, {"limit", 5}]
          ] do
        assert_raise ArgumentError, ~r/rate_limit/, fn ->
          Client.new(api_key: "k", rate_limit: rate_limit)
        end
      end
    end

    test "raises on a map rate limit, which is not a keyword list" do
      assert_raise ArgumentError, ~r/rate_limit/, fn ->
        Client.new(api_key: "k", rate_limit: %{limit: 5, scale_ms: 1000})
      end
    end

    test "raises without an API key" do
      assert_raise ArgumentError, ~r/api_key/, fn -> Client.new([]) end
    end

    test "raises on a blank API key" do
      assert_raise ArgumentError, ~r/api_key/, fn -> Client.new(api_key: "  ") end
      assert_raise ArgumentError, ~r/api_key/, fn -> Client.new(api_key: nil) end
    end

    test "raises on an unknown option" do
      assert_raise ArgumentError, ~r/:nope/, fn -> Client.new(api_key: "k", nope: 1) end
    end
  end

  test "put_token/2 sets the token" do
    token = token(3600)
    assert %Client{token: ^token} = Client.put_token(Client.new(api_key: "k"), token)
  end

  describe "fingerprint/1" do
    test "is lowercase SHA-256 hex of the base URL and the key" do
      expected =
        Base.encode16(:crypto.hash(:sha256, "https://personal.connectapi.garmin.com\0k"),
          case: :lower
        )

      assert Client.fingerprint(Client.new(api_key: "k")) == expected
    end

    test "differs by key and by domain" do
      base = Client.fingerprint(Client.new(api_key: "k"))

      refute base == Client.fingerprint(Client.new(api_key: "other"))
      refute base == Client.fingerprint(Client.new(api_key: "k", domain: "garmin.cn"))
    end
  end

  describe "inspect" do
    test "shows the domain and a token marker, never the key or the token" do
      token = token(3600)
      output = inspect(Client.new(api_key: "super-secret-key", token: token))

      assert output =~ "garmin.com"
      assert output =~ "Nimrag.Personal.Token"
      refute output =~ "super-secret-key"
      refute output =~ token.access_token
    end

    test "shows no token when there is none" do
      assert inspect(Client.new(api_key: "k")) =~ "token: nil"
    end
  end
end

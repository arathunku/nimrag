defmodule Nimrag.ErrorTest do
  use ExUnit.Case, async: true

  describe "message/1" do
    test "a rate limit says when to retry" do
      error = %Nimrag.Error{reason: {:rate_limited, 1500}}

      assert Exception.message(error) == "rate limited, retry in 1500ms"
    end

    test "an invalid host names the host" do
      error = %Nimrag.Error{reason: {:invalid_host, "evil.test"}}

      assert Exception.message(error) ==
               ~s(refusing a request to "evil.test", only the client's own host is allowed)
    end

    test "an invalid response shows what the schema rejected" do
      error = %Nimrag.Error{reason: {:invalid_response, "expected an integer", %{"a" => "x"}}}

      assert Exception.message(error) ==
               ~s(response doesn't match its schema: "expected an integer")
    end

    test "an unexpected body shows the body" do
      error = %Nimrag.Error{reason: {:unexpected_body, "text"}}

      assert Exception.message(error) ==
               ~s(expected a JSON object or list as the response body, got "text")
    end

    test "an unexpected body is cut short, so a large body doesn't land in logs" do
      error = %Nimrag.Error{reason: {:unexpected_body, String.duplicate("x", 1000)}}

      assert String.length(Exception.message(error)) < 200
    end

    test "a token error names the status of the token endpoint's response" do
      error = %Nimrag.Error{reason: {:token, %Req.Response{status: 401}}}

      assert Exception.message(error) == "token request failed: token endpoint answered 401"
    end

    test "a token error with an exception reason uses the exception's message" do
      error = %Nimrag.Error{reason: {:token, %Req.TransportError{reason: :econnrefused}}}

      assert Exception.message(error) == "token request failed: connection refused"
    end

    test "a token error with any other reason inspects it" do
      error = %Nimrag.Error{reason: {:token, :invalid_jwt}}

      assert Exception.message(error) == "token request failed: :invalid_jwt"
    end
  end
end

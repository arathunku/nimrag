defmodule Nimrag.Personal.TokenTest do
  use ExUnit.Case, async: true

  import Nimrag.ApiHelper

  alias Nimrag.Personal.Token

  describe "from_jwt/1" do
    test "reads exp as unix seconds" do
      jwt = jwt(1_700_000_000)

      assert {:ok, %Token{access_token: ^jwt, expires_at: ~U[2023-11-14 22:13:20Z]}} =
               Token.from_jwt(jwt)
    end

    test "tolerates base64 padding in the payload" do
      payload = Base.url_encode64(~s({"exp":1700000000,"a":"b"}), padding: true)
      assert String.ends_with?(payload, "=")

      assert {:ok, %Token{expires_at: ~U[2023-11-14 22:13:20Z]}} =
               Token.from_jwt("e30.#{payload}.sig")
    end

    test "rejects a token without 3 segments" do
      assert {:error, :invalid_jwt} = Token.from_jwt("abc")
      assert {:error, :invalid_jwt} = Token.from_jwt("a.b")
      assert {:error, :invalid_jwt} = Token.from_jwt(jwt(1_700_000_000) <> ".extra")
    end

    test "rejects a payload that is not base64" do
      assert {:error, :invalid_jwt} = Token.from_jwt("e30.!!!.sig")
    end

    test "rejects a payload that is not a JSON object" do
      for payload <- ["not json", "[1]", "null"] do
        assert {:error, :invalid_jwt} =
                 Token.from_jwt("e30.#{Base.url_encode64(payload, padding: false)}.sig")
      end
    end

    test "floors a fractional exp" do
      claims = Base.url_encode64(~s({"exp":1700000000.9}), padding: false)

      assert {:ok, %Token{expires_at: ~U[2023-11-14 22:13:20Z]}} =
               Token.from_jwt("e30.#{claims}.sig")
    end

    test "rejects a payload without a numeric exp" do
      for claims <- [~s({"sub":"a"}), ~s({"exp":"soon"}), ~s({"exp":null})] do
        assert {:error, :invalid_jwt} =
                 Token.from_jwt("e30.#{Base.url_encode64(claims, padding: false)}.sig")
      end
    end

    test "rejects an exp that is not a unix time" do
      huge = Base.url_encode64(~s({"exp":#{String.duplicate("9", 30)}}), padding: false)
      assert {:error, :invalid_jwt} = Token.from_jwt("e30.#{huge}.sig")
    end
  end

  describe "expires_within?/2" do
    test "is true when the token expires inside the window" do
      assert Token.expires_within?(token(1800), 3600)
    end

    test "is false when the token outlives the window" do
      refute Token.expires_within?(token(2 * 3600), 3600)
    end

    test "counts whole seconds rounded down: an hour and a fraction left is inside a 1h window" do
      assert Token.expires_within?(token(3601), 3600)
      refute Token.expires_within?(token(3602), 3600)
    end

    test "is true for a token already expired" do
      assert Token.expires_within?(token(-10), 0)
    end
  end

  test "inspect hides the access token" do
    token = token(3600)

    refute inspect(token) =~ token.access_token
    assert inspect(token) =~ "expires_at"
  end
end

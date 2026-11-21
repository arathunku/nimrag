defmodule Nimrag.Personal.Auth do
  @moduledoc """
  Exchanges a Personal API key for a bearer token.

  Failures are returned as `{:error, reason}`, see `t:error/0`.
  """

  alias Nimrag.Personal.Client
  alias Nimrag.Personal.Token

  @typedoc """
  A `Req.Response` for a non-2xx status, `:invalid_jwt` for a body that isn't a JWT, or a
  transport exception.
  """
  @type error() :: Req.Response.t() | :invalid_jwt | Exception.t()

  @token_path "/personalapitoken-service/personal-api/personal-api-key/token"
  # Matches Garmin's Python SDK: refresh when the token has 1h or less left.
  @refresh_window_seconds 3600

  @doc """
  Requests a new token with the client's API key.

  Sent directly on the client's `req`, so it skips the bearer and rate limit steps of
  `Nimrag.Api`. A non-2xx response, a redirect included, is returned as
  `{:error, %Req.Response{}}`: the API key is never sent to a redirect target.
  """
  @spec obtain_token(Client.t()) :: {:ok, Token.t()} | {:error, error()}
  def obtain_token(%Client{req: req, api_key: api_key}) do
    req
    |> Req.request(
      method: :post,
      url: @token_path,
      headers: [authorization: "ApiKey #{api_key}", accept: "*/*"],
      decode_body: false,
      redirect: false
    )
    |> case do
      {:ok, %Req.Response{status: status, body: body}} when status in 200..299 ->
        parse_token(body)

      {:ok, %Req.Response{} = resp} ->
        {:error, resp}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Returns the client unchanged when its token has more than an hour left (see
  `Nimrag.Personal.Token.expires_within?/2`). Otherwise, or without a token, it requests a new
  one and returns the client with the token Garmin issued, whatever its lifetime.

  `Nimrag.Api.get/2` returns an error from here as `{:error, %Nimrag.Error{reason: {:token,
  reason}}}`.
  """
  @spec ensure_token(Client.t()) :: {:ok, Client.t()} | {:error, error()}
  def ensure_token(%Client{token: token} = client) do
    if token && !Token.expires_within?(token, @refresh_window_seconds) do
      {:ok, client}
    else
      with {:ok, token} <- obtain_token(client), do: {:ok, Client.put_token(client, token)}
    end
  end

  defp parse_token(body), do: body |> String.trim() |> Token.from_jwt()
end

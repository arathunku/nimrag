defmodule Nimrag.Personal.Token do
  @moduledoc """
  Short-lived bearer token (a JWT) obtained from a Personal API key.

  The signature is not checked: the token is only ever sent back to Garmin, which does.
  """

  @derive {Inspect, except: [:access_token]}
  @enforce_keys [:access_token, :expires_at]
  defstruct [:access_token, :expires_at]

  @type t() :: %__MODULE__{access_token: String.t(), expires_at: DateTime.t()}

  @doc """
  Builds a token from a JWT, reading `expires_at` from its `exp` claim (unix seconds, a
  fraction is rounded down).
  """
  @spec from_jwt(String.t()) :: {:ok, t()} | {:error, :invalid_jwt}
  def from_jwt(jwt) when is_binary(jwt) do
    with [_header, payload, _signature] <- String.split(jwt, "."),
         {:ok, json} <- Base.url_decode64(payload, padding: false),
         {:ok, %{"exp" => exp}} when is_number(exp) <- Jason.decode(json),
         {:ok, expires_at} <- DateTime.from_unix(floor(exp)) do
      {:ok, %__MODULE__{access_token: jwt, expires_at: expires_at}}
    else
      _ -> {:error, :invalid_jwt}
    end
  end

  @doc """
  Returns true when the token has `seconds` or fewer left, or already expired. The remaining
  time counts in whole seconds, rounded down: with a `seconds` of 3600, a token with 3600.5
  seconds left counts as expiring.
  """
  @spec expires_within?(t(), seconds :: integer()) :: boolean()
  def expires_within?(%__MODULE__{expires_at: expires_at}, seconds) do
    DateTime.diff(expires_at, DateTime.utc_now()) <= seconds
  end
end

defmodule Nimrag.Personal.Client do
  @moduledoc """
  Struct holding everything needed to make requests to Garmin's Personal API.

  See `new/1` for the configuration.
  """

  alias Nimrag.Personal.Token

  @type t() :: %__MODULE__{
          req: Req.Request.t(),
          domain: String.t(),
          api_key: String.t(),
          token: Token.t() | nil,
          rate_limit: [scale_ms: pos_integer(), limit: pos_integer()] | false
        }

  @enforce_keys [:req, :domain, :api_key, :rate_limit]
  defstruct [:req, :domain, :api_key, :token, :rate_limit]

  # Options passed to Hammer, there are no official API limits so let's be good citizens!
  @default_rate_limit [scale_ms: 30_000, limit: 60]
  @known_opts [:api_key, :domain, :req_options, :rate_limit, :token]

  @doc """
  Builds the client. Requests go to `https://personal.connectapi.<domain>`.

  Options:

  * `:api_key` - Personal API key, required.
  * `:domain` - Garmin's domain, `"garmin.com"` by default (`"garmin.cn"` for China).
  * `:req_options` - custom `Req` options for all requests, except `:base_url`, which comes
    from `:domain`.
  * `:rate_limit` - `[scale_ms: 30_000, limit: 60]` by default, or `false` to disable. Both keys
    are required, positive integers, in any order.
  * `:token` - a `Nimrag.Personal.Token` to start with, for example one read from a cache.
    Without one, the first request exchanges the API key for a token.

  Raises `ArgumentError` when `:api_key` is missing or blank, `:rate_limit` is malformed,
  `:req_options` has a `:base_url`, or an option is unknown.
  """
  @spec new(Keyword.t()) :: t()
  def new(opts) when is_list(opts) do
    case Keyword.keys(opts) -- @known_opts do
      [] -> :ok
      unknown -> raise ArgumentError, "unknown option(s): #{inspect(unknown)}"
    end

    api_key = Keyword.get(opts, :api_key)

    if !(is_binary(api_key) and String.trim(api_key) != "") do
      raise ArgumentError, ":api_key is required and can't be blank"
    end

    domain = Keyword.get(opts, :domain, "garmin.com")
    req_options = Keyword.get(opts, :req_options, [])

    if Keyword.has_key?(req_options, :base_url) do
      raise ArgumentError, ":req_options can't set :base_url, it comes from :domain"
    end

    req_options = Keyword.put(req_options, :base_url, base_url(domain))

    %__MODULE__{
      req: Req.new(req_options),
      domain: domain,
      api_key: api_key,
      token: Keyword.get(opts, :token),
      rate_limit: opts |> Keyword.get(:rate_limit, @default_rate_limit) |> rate_limit!()
    }
  end

  defp base_url(domain), do: "https://personal.connectapi.#{domain}"

  defp rate_limit!(false), do: false

  defp rate_limit!(rate_limit) do
    with true <- Keyword.keyword?(rate_limit),
         [limit: limit, scale_ms: scale_ms]
         when is_integer(limit) and limit > 0 and is_integer(scale_ms) and scale_ms > 0 <-
           Enum.sort(rate_limit) do
      [scale_ms: scale_ms, limit: limit]
    else
      _ ->
        raise ArgumentError,
              ":rate_limit must be false or [scale_ms: pos_integer, limit: pos_integer], " <>
                "got: #{inspect(rate_limit)}"
    end
  end

  @doc """
  Sets the bearer token.
  """
  @spec put_token(t(), Token.t()) :: t()
  def put_token(%__MODULE__{} = client, %Token{} = token), do: %{client | token: token}

  @doc """
  Identifies the account and host without exposing the API key: a SHA-256 of the base URL and
  the key, in lowercase hex.
  """
  @spec fingerprint(t()) :: String.t()
  def fingerprint(%__MODULE__{req: req, api_key: api_key}) do
    Base.encode16(:crypto.hash(:sha256, req.options.base_url <> "\0" <> api_key), case: :lower)
  end
end

defimpl Inspect, for: Nimrag.Personal.Client do
  import Inspect.Algebra

  def inspect(client, opts) do
    details =
      to_doc([domain: client.domain, token: client.token && "#Nimrag.Personal.Token<...>"], opts)

    concat(["#Nimrag.Personal.Client<", details, ">"])
  end
end

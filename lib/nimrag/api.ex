defmodule Nimrag.Api do
  @moduledoc """
  Makes requests to Garmin's Personal API **after** a `Nimrag.Personal.Client` is built.

  The bearer token is requested or refreshed automatically before a request, so a successful
  call returns `{:ok, %Req.Response{}, client}` and the updated client must be used for the next
  one.

  A failure is one of three shapes:

  * `{:error, %Req.Response{}}` - Garmin answered with a non-2xx status.
  * `{:error, %Nimrag.Error{}}` - nimrag failed: the rate limit denied the request, the URL is
    for another host, no token could be obtained, or a typed function couldn't decode a 200
    body. Its `reason` tells them apart.
  * `{:error, exception}` - a transport error during a request, for example
    `Req.TransportError`.

  After an error, the client with any token exchanged during the call is in
  `response.private.client` of a `Req.Response` and in the `client` field of a
  `Nimrag.Error`. A transport error carries no client.
  """

  alias Nimrag.Personal.Auth
  alias Nimrag.Personal.Client

  @doc """
  Sends a GET request with `opts` (`Req` options, `:url` being relative to the client's host)
  and the client's bearer token.

  Applies the client's rate limit first, then requests or refreshes the token when needed. Returns
  `{:ok, response, client}` for a 2xx status, `client` being the one to use for the next call.
  A retry by `Req` repeats the rate limit check but not the token exchange: once a token is
  ready, the retries of the call reuse it.

  Errors are described in the module doc.
  """
  @spec get(Client.t(), Keyword.t()) ::
          {:ok, Req.Response.t(), Client.t()}
          | {:error, Req.Response.t() | Nimrag.Error.t() | Exception.t()}
  def get(%Client{} = client, opts) do
    client.req
    |> Req.merge(opts)
    |> Req.Request.put_private(:client, client)
    |> Req.Request.append_request_steps(
      req_nimrag_rate_limit: &rate_limit/1,
      req_nimrag_bearer: &bearer/1
    )
    |> Req.Request.append_response_steps(req_nimrag_attach_client: &attach_client/1)
    |> Req.get()
    |> case do
      {:ok, %Req.Response{status: status} = resp} when status in 200..299 ->
        {:ok, resp, Req.Response.get_private(resp, :client)}

      {:ok, %Req.Response{} = resp} ->
        {:error, resp}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  A 200 decodes into `data_module`, a 204 returns `nil` data, and any other 2xx returns
  `{:error, resp}`. A 200 whose body `data_module` rejects returns a `Nimrag.Error` with the
  reason `{:invalid_response, error, body}`, `body` being the JSON object that failed. A 200
  whose body is neither an object nor a list returns one with `{:unexpected_body, body}`. An
  error from `get/2` passes through.

  The `Nimrag.Error` is built here: `from_api_response/1` of a schema module returns the bare
  `{:invalid_response, error, body}` tuple, so it stays usable on its own.
  """
  @spec response_as_data({:ok, Req.Response.t(), Client.t()}, data_module :: atom()) ::
          {:ok, any(), Client.t()} | {:error, Req.Response.t() | Nimrag.Error.t()}
  @spec response_as_data({:error, any()}, data_module :: atom()) :: {:error, any()}
  def response_as_data({:ok, %Req.Response{status: 200, body: body}, client}, data_module) do
    case do_response_as_data(body, data_module) do
      {:ok, data} -> {:ok, data, client}
      {:error, reason} -> {:error, %Nimrag.Error{reason: reason, client: client}}
    end
  end

  def response_as_data({:ok, %Req.Response{status: 204}, client}, _data_module) do
    {:ok, nil, client}
  end

  def response_as_data({:ok, %Req.Response{} = resp, _client}, _data_module), do: {:error, resp}

  def response_as_data({:error, error}, _data_module), do: {:error, error}

  @doc """
  Builds Req `params` from call options: `mapping` lists the accepted option keys with their
  names in the API spec.

  A `Date` becomes ISO8601 and a list becomes repeated keys (`sport=A&sport=B`). Raises
  `ArgumentError` on a key missing from `mapping`. A `nil` value or an empty list omits the key.
  """
  @spec query(Keyword.t(), [{atom(), String.t()}]) :: [{String.t(), term()}]
  def query(opts, mapping) do
    Enum.flat_map(opts, fn {key, value} ->
      name =
        case List.keyfind(mapping, key, 0) do
          {^key, name} -> name
          nil -> raise ArgumentError, "unknown query option #{inspect(key)}"
        end

      value |> List.wrap() |> Enum.map(&{name, query_value(&1)})
    end)
  end

  @doc """
  Formats a value for a URL path segment.
  """
  @spec path_value(Date.t() | String.t() | integer()) :: String.t()
  def path_value(%Date{} = date), do: Date.to_iso8601(date)
  def path_value(value) when is_binary(value), do: value
  def path_value(value) when is_integer(value), do: Integer.to_string(value)

  defp query_value(%Date{} = date), do: Date.to_iso8601(date)
  defp query_value(value), do: value

  defp do_response_as_data(body, data_module) when is_map(body) do
    data_module.from_api_response(body)
  end

  defp do_response_as_data(body, data_module) when is_list(body) do
    data =
      Enum.map(body, fn element ->
        with {:ok, data} <- data_module.from_api_response(element) do
          data
        end
      end)

    first_error =
      Enum.find(data, fn
        {:error, _} -> true
        _ -> false
      end)

    first_error || {:ok, data}
  end

  defp do_response_as_data(body, _data_module) do
    {:error, {:unexpected_body, body}}
  end

  defp rate_limit(req) do
    client = Req.Request.get_private(req, :client)

    case client.rate_limit do
      false ->
        req

      rate_limit ->
        key = "#{host(client)}:#{Client.fingerprint(client)}"
        scale_ms = Keyword.fetch!(rate_limit, :scale_ms)

        case Nimrag.RateLimit.hit(key, scale_ms, Keyword.fetch!(rate_limit, :limit)) do
          {:allow, _count} -> req
          {:deny, retry_after_ms} -> halt(req, {:rate_limited, retry_after_ms})
        end
    end
  end

  # Req re-runs the request steps on a retry with the request as the last run left it, so the
  # refreshed client and the `:token_ensured` flag go back into the request's private: a retry
  # reuses that token even when it has under an hour left, which `Auth.ensure_token/1` would
  # exchange again.
  defp bearer(req) do
    client = Req.Request.get_private(req, :client)

    with :ok <- check_host(req.url, host(client)),
         {:ok, client} <- ensure_token_once(req, client) do
      req
      |> Req.Request.put_private(:client, client)
      |> Req.Request.put_private(:token_ensured, true)
      |> Req.Request.put_header("authorization", "Bearer #{client.token.access_token}")
    else
      :invalid_host -> halt(req, {:invalid_host, req.url.host})
      {:error, reason} -> halt(req, {:token, reason})
    end
  end

  defp ensure_token_once(req, client) do
    if Req.Request.get_private(req, :token_ensured, false),
      do: {:ok, client},
      else: Auth.ensure_token(client)
  end

  defp halt(req, reason) do
    error = %Nimrag.Error{reason: reason, client: Req.Request.get_private(req, :client)}
    Req.Request.halt(req, error)
  end

  defp check_host(%URI{scheme: "https", host: host, port: 443}, host), do: :ok
  defp check_host(_url, _host), do: :invalid_host

  defp attach_client({req, resp}) do
    {req, Req.Response.put_private(resp, :client, Req.Request.get_private(req, :client))}
  end

  defp host(%Client{req: req}), do: URI.parse(req.options.base_url).host
end

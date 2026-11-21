defmodule Nimrag.Error do
  @moduledoc """
  Why a call failed inside nimrag: the client refused the request, no bearer token could be
  obtained, or Garmin's response didn't decode. A non-2xx status and a transport error are not
  wrapped, see `Nimrag.Api` for all three error shapes.

  Returned as `{:error, %Nimrag.Error{}}` by `Nimrag.Api.get/2` and the `Nimrag.Personal`
  functions. Match on `reason` to tell a failure to retry from one that needs a fix:

  * `{:rate_limited, retry_after_ms}` - the client's own rate limit denied the request, nothing
    was sent. Retry after `retry_after_ms`.
  * `{:invalid_host, host}` - the request URL points to a host other than the client's, nothing
    was sent.
  * `{:token, reason}` - no bearer token could be obtained. `reason` is what
    `Nimrag.Personal.Auth.ensure_token/1` returned: a `Req.Response` (a 401 or 403 typically
    means a wrong or revoked API key), `:invalid_jwt`, or a transport exception.
  * `{:invalid_response, error, body}` - a 200 whose JSON body doesn't match the schema.
    `error` is what the schema rejected and `body` the JSON that failed.
  * `{:unexpected_body, body}` - a 200 whose body is neither a JSON object nor a list.

  `client` is the client at the failure, with any token exchanged during the call. Use it for
  the next call instead of the one you passed in.
  """

  alias Nimrag.Personal.Auth
  alias Nimrag.Personal.Client

  @type reason() ::
          {:rate_limited, retry_after_ms :: non_neg_integer()}
          | {:invalid_host, host :: String.t() | nil}
          | {:token, Auth.error()}
          | {:invalid_response, error :: term(), body :: term()}
          | {:unexpected_body, body :: term()}

  @type t() :: %__MODULE__{reason: reason(), client: Client.t()}

  defexception [:reason, :client]

  @impl Exception
  def message(%__MODULE__{reason: {:rate_limited, retry_after_ms}}) do
    "rate limited, retry in #{retry_after_ms}ms"
  end

  def message(%__MODULE__{reason: {:invalid_host, host}}) do
    "refusing a request to #{inspect(host)}, only the client's own host is allowed"
  end

  def message(%__MODULE__{reason: {:token, reason}}) do
    "token request failed: #{describe(reason)}"
  end

  def message(%__MODULE__{reason: {:invalid_response, error, _body}}) do
    "response doesn't match its schema: #{inspect(error)}"
  end

  def message(%__MODULE__{reason: {:unexpected_body, body}}) do
    "expected a JSON object or list as the response body, got #{inspect(body, limit: 5, printable_limit: 80)}"
  end

  defp describe(%Req.Response{status: status}), do: "token endpoint answered #{status}"
  defp describe(%{__exception__: true} = exception), do: Exception.message(exception)
  defp describe(reason), do: inspect(reason)
end

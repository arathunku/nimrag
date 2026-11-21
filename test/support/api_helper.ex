defmodule Nimrag.ApiHelper do
  @moduledoc false

  alias Nimrag.Personal.Client
  alias Nimrag.Personal.Token

  @doc "Unsigned JWT whose payload carries `exp` (unix seconds)."
  @spec jwt(integer()) :: String.t()
  def jwt(exp) do
    Enum.map_join([%{alg: "none"}, %{exp: exp}], ".", &segment/1) <> ".sig"
  end

  @doc "Token expiring `seconds` from now."
  @spec token(integer()) :: Token.t()
  def token(seconds) do
    {:ok, token} = seconds |> exp_in() |> jwt() |> Token.from_jwt()
    token
  end

  @doc "Unix seconds `seconds` from now."
  @spec exp_in(integer()) :: integer()
  def exp_in(seconds), do: System.os_time(:second) + seconds

  @doc """
  Client talking to the `Req.Test` stub `Nimrag.Api`, with no rate limit and a token valid for 2h.
  """
  @spec client(Keyword.t()) :: Client.t()
  def client(opts \\ []) do
    [
      api_key: "test-api-key",
      req_options: [plug: {Req.Test, Nimrag.Api}],
      rate_limit: false,
      token: token(2 * 3600)
    ]
    |> Keyword.merge(opts)
    |> Client.new()
  end

  @fixtures_dir Path.expand("../fixtures/personal", __DIR__)

  @doc """
  Real response of the operation `name`, decoded from `<name>.json` in `dir`, or `:none`.
  """
  @spec fixture(atom(), Path.t()) :: {:ok, term()} | :none
  def fixture(name, dir \\ @fixtures_dir) do
    file = Path.join(dir, "#{name}.json")

    case File.read(file) do
      {:ok, json} -> {:ok, Jason.decode!(json)}
      {:error, :enoent} -> :none
      {:error, reason} -> raise File.Error, reason: reason, action: "read", path: file
    end
  end

  defp segment(claims), do: claims |> Jason.encode!() |> Base.url_encode64(padding: false)
end

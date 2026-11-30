defmodule Nimrag.Api.Data do
  @moduledoc false

  # Helper module for transforming API responses into proper structs
  # Uses https://github.com/mhanberg/schematic and adds
  import Schematic

  defmacro __using__(_) do
    quote do
      import Nimrag.Api.Data
      import Schematic

      alias Nimrag.Api

      @doc """
      Decodes `resp` (a JSON-shaped value with string keys) into this schema.

      Returns `{:invalid_response, error, resp}` as the error when it doesn't match.
      """
      @spec from_api_response(term()) ::
              {:ok, term()} | {:error, {:invalid_response, term(), term()}}
      def from_api_response(resp) do
        Nimrag.Api.Data.from_api_response(resp, __MODULE__)
      end
    end
  end

  @doc """
  Decodes `resp` with the schematic of `module`, returning `{:invalid_response, error, resp}` as
  the error when it doesn't match.
  """
  @spec from_api_response(term(), module()) ::
          {:ok, term()} | {:error, {:invalid_response, term(), term()}}
  def from_api_response(resp, module) do
    case unify(module.schematic(), resp) do
      {:error, err} -> {:error, {:invalid_response, err, resp}}
      {:ok, data} -> {:ok, data}
    end
  end

  @doc """
  An ISO8601 date string (`"2026-11-20"`) or datetime string (with or without an offset or a
  fraction), decoded to a `Date`. A datetime gives the date part as written, its offset is not
  applied.
  """
  @spec date() :: Schematic.t()
  def date do
    raw(
      fn
        i, :to -> match?({:ok, _}, parse_date(i))
        i, :from -> match?(%Date{}, i)
      end,
      transform: fn
        i, :to ->
          {:ok, dt} = parse_date(i)
          dt

        i, :from ->
          Date.to_iso8601(i)
      end
    )
  end

  @doc """
  Unlike Schematic's `float()`, accepts integers: JSON does not tell `1` from `1.0`.
  """
  @spec number() :: Schematic.t()
  def number, do: raw(&is_number/1, message: "expected a number")

  @doc """
  ISO8601 with an offset, ISO8601 without one (taken as UTC) or integer epoch milliseconds,
  decoded to a `DateTime`.
  """
  @spec datetime() :: Schematic.t()
  def datetime do
    raw(
      fn
        i, :to -> match?({:ok, _}, parse_datetime(i))
        i, :from -> match?(%DateTime{}, i)
      end,
      transform: fn
        i, :to ->
          {:ok, dt} = parse_datetime(i)
          dt

        i, :from ->
          DateTime.to_iso8601(i)
      end
    )
  end

  @doc """
  A wall-clock time without a zone, decoded to a `NaiveDateTime`. Accepts ISO8601 with or without
  a fraction (an offset is not applied, the time is kept as written) or integer epoch
  milliseconds that encode the wall-clock time as if it were UTC.
  """
  @spec naive_datetime() :: Schematic.t()
  def naive_datetime do
    raw(
      fn
        i, :to -> match?({:ok, _}, parse_naive_datetime(i))
        i, :from -> match?(%NaiveDateTime{}, i)
      end,
      transform: fn
        i, :to ->
          {:ok, dt} = parse_naive_datetime(i)
          dt

        i, :from ->
          NaiveDateTime.to_iso8601(i)
      end
    )
  end

  @doc """
  `"HH:MM"` or `"HH:MM:SS"`, decoded to a `Time`.
  """
  @spec time() :: Schematic.t()
  def time do
    raw(
      fn
        i, :to -> match?({:ok, _}, parse_time(i))
        i, :from -> match?(%Time{}, i)
      end,
      transform: fn
        i, :to ->
          {:ok, t} = parse_time(i)
          t

        i, :from ->
          Time.to_iso8601(i)
      end
    )
  end

  defp parse_date(i) when is_binary(i) do
    case Date.from_iso8601(i) do
      {:ok, _} = ok ->
        ok

      {:error, _} ->
        with {:ok, naive} <- NaiveDateTime.from_iso8601(i),
             do: {:ok, NaiveDateTime.to_date(naive)}
    end
  end

  defp parse_date(_), do: :error

  defp parse_datetime(i) when is_integer(i), do: DateTime.from_unix(i, :millisecond)

  defp parse_datetime(i) when is_binary(i) do
    case DateTime.from_iso8601(i) do
      {:ok, dt, _offset} ->
        {:ok, dt}

      {:error, :missing_offset} ->
        with {:ok, naive} <- NaiveDateTime.from_iso8601(i),
             do: DateTime.from_naive(naive, "Etc/UTC")

      {:error, _} = error ->
        error
    end
  end

  defp parse_datetime(_), do: :error

  defp parse_naive_datetime(i) when is_integer(i) do
    with {:ok, dt} <- DateTime.from_unix(i, :millisecond), do: {:ok, DateTime.to_naive(dt)}
  end

  defp parse_naive_datetime(i) when is_binary(i), do: NaiveDateTime.from_iso8601(i)
  defp parse_naive_datetime(_), do: :error

  defp parse_time(i) when is_binary(i) do
    if String.match?(i, ~r/^\d{2}:\d{2}$/),
      do: Time.from_iso8601(i <> ":00"),
      else: Time.from_iso8601(i)
  end

  defp parse_time(_), do: :error
end

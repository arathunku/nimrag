defmodule Nimrag.Codegen.SpecFetch do
  @moduledoc false

  # Garmin ships its OpenAPI spec inside the JS bundle of the swagger docs page, as the
  # single-quoted literal of `JSON.parse('{"openapi":...}')`. The bundle's name carries a hash
  # that changes on every deploy, so it is found through the page's HTML. The site is built with
  # Gatsby, and the bundle of a file-system routed page is named after its path, as observed on
  # the live page: `/gc-developer-program/personal/swagger-docs/` becomes
  # `component---src-pages-gc-developer-program-personal-swagger-docs-js-<hash>.js`. A page
  # whose path has characters Gatsby rewrites (uppercase, digits, underscores) may not map
  # one-to-one.

  @literal_open "JSON.parse('"
  @literal_start @literal_open <> ~S|{"openapi"|

  @doc """
  Absolute URL of the swagger docs script referenced by `html`, resolved against `base_url`.

  The script is the one named after the path of `base_url`, see the naming rule above.
  """
  @spec bundle_url(String.t(), String.t()) :: String.t()
  def bundle_url(html, base_url) do
    case Regex.run(script_path(base_url), html) do
      [path] ->
        base_url |> URI.merge(path) |> URI.to_string()

      nil ->
        Mix.raise(
          "no swagger docs script found in the page at #{base_url}, " <>
            "its layout may have changed"
        )
    end
  end

  @doc """
  The spec decoded from the `JSON.parse('...')` literal of `bundle_js`.

  The literal is unescaped with the JS rules for `\\u` plus four hex digits (not surrogates),
  `\\xHH`, `\\n`, `\\t`, `\\r`, `\\b`, `\\f`, `\\v` and `\\0`. A `\\0` before a digit, a legacy
  octal escape (`\\1` to `\\7`) and a line continuation (a backslash before a newline) raise
  `Mix.Error`. A backslash before any other character gives that character.
  """
  @spec extract_spec(String.t()) :: map()
  def extract_spec(bundle_js) do
    spec =
      bundle_js
      |> literal!()
      |> unescape([])
      |> Jason.decode!()

    if !match?(%{"openapi" => _, "paths" => _}, spec) do
      Mix.raise(~s(the decoded spec has no "openapi" and "paths" keys))
    end

    spec
  end

  @doc """
  The spec as pretty JSON with keys sorted recursively and a trailing newline, the way
  `jq -S .` prints it.
  """
  @spec encode(map()) :: String.t()
  def encode(spec), do: Jason.encode!(sort_keys(spec), pretty: true) <> "\n"

  defp sort_keys(%{} = map) do
    map
    |> Enum.sort_by(&elem(&1, 0))
    |> Enum.map(fn {key, value} -> {key, sort_keys(value)} end)
    |> Jason.OrderedObject.new()
  end

  defp sort_keys(list) when is_list(list), do: Enum.map(list, &sort_keys/1)
  defp sort_keys(value), do: value

  defp script_path(page_url) do
    page =
      (URI.parse(page_url).path || "")
      |> String.trim("/")
      |> String.replace("/", "-")

    Regex.compile!("/component---src-pages-#{Regex.escape(page)}-js-[\\w-]+\\.js")
  end

  defp literal!(bundle_js) do
    case :binary.match(bundle_js, @literal_start) do
      {start, _length} ->
        skip = start + byte_size(@literal_open)
        binary_part(bundle_js, skip, byte_size(bundle_js) - skip)

      :nomatch ->
        Mix.raise(
          "no JSON.parse literal of the spec found in the bundle, its layout may have changed"
        )
    end
  end

  defp unescape(<<"'", _rest::binary>>, acc), do: acc |> Enum.reverse() |> IO.iodata_to_binary()

  defp unescape(<<>>, _acc), do: Mix.raise("the JSON.parse literal of the spec is not terminated")

  defp unescape(<<"\\u", hex::binary-size(4), rest::binary>>, acc) do
    with true <- hex =~ ~r/\A[0-9a-fA-F]{4}\z/,
         code = String.to_integer(hex, 16),
         true <- code not in 0xD800..0xDFFF do
      unescape(rest, [<<code::utf8>> | acc])
    else
      _ -> Mix.raise("unsupported unicode escape \\u#{hex} in the spec literal")
    end
  end

  defp unescape(<<"\\n", rest::binary>>, acc), do: unescape(rest, ["\n" | acc])
  defp unescape(<<"\\t", rest::binary>>, acc), do: unescape(rest, ["\t" | acc])
  defp unescape(<<"\\r", rest::binary>>, acc), do: unescape(rest, ["\r" | acc])
  defp unescape(<<"\\b", rest::binary>>, acc), do: unescape(rest, [8 | acc])
  defp unescape(<<"\\f", rest::binary>>, acc), do: unescape(rest, [12 | acc])
  defp unescape(<<"\\v", rest::binary>>, acc), do: unescape(rest, [11 | acc])

  defp unescape(<<"\\0", digit, _rest::binary>>, _acc) when digit in ?0..?9,
    do: Mix.raise("unsupported escape \\0#{<<digit>>} in the spec literal")

  defp unescape(<<"\\0", rest::binary>>, acc), do: unescape(rest, [0 | acc])

  defp unescape(<<"\\x", hex::binary-size(2), rest::binary>>, acc) do
    if hex =~ ~r/\A[0-9a-fA-F]{2}\z/ do
      unescape(rest, [<<String.to_integer(hex, 16)::utf8>> | acc])
    else
      Mix.raise("unsupported escape \\x#{hex} in the spec literal")
    end
  end

  defp unescape(<<"\\", char, _rest::binary>>, _acc) when char in ?1..?7 or char in [?\n, ?\r],
    do: Mix.raise("unsupported escape \\#{<<char>>} in the spec literal")

  defp unescape(<<"\\", char, rest::binary>>, acc), do: unescape(rest, [char | acc])
  defp unescape(<<char, rest::binary>>, acc), do: unescape(rest, [char | acc])
end

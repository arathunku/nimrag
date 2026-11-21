defmodule Nimrag.SpecSample do
  @moduledoc false

  alias Nimrag.Codegen.Schema

  @doc """
  A JSON-shaped value (string keys) shaped like `schema`, with `$ref`s read from `spec`. A
  `$ref` already being expanded gives `nil`, so a recursive schema ends.
  """
  @spec body(map(), map()) :: term()
  def body(spec, schema), do: build(spec, schema, [])

  defp build(_spec, %{"example" => example}, _path), do: example

  defp build(spec, %{"$ref" => ref}, path), do: expand(spec, ref, path)

  defp build(spec, %{"allOf" => [%{"$ref" => ref}]}, path), do: expand(spec, ref, path)

  defp build(spec, schema, path) do
    case schema do
      %{"enum" => [first | _]} ->
        first

      %{"type" => "string"} ->
        string(schema["format"])

      %{"type" => "integer"} ->
        1

      %{"type" => "number"} ->
        1.5

      %{"type" => "boolean"} ->
        true

      %{"type" => "array"} ->
        [build(spec, Map.get(schema, "items", %{}), path)]

      %{"additionalProperties" => values} when is_map(values) ->
        %{"key" => build(spec, values, path)}

      %{"properties" => properties} ->
        Map.new(properties, fn {k, v} -> {k, build(spec, v, path)} end)

      _ ->
        nil
    end
  end

  defp expand(spec, ref, path) do
    name = Schema.ref_name!(ref, spec)

    if name in path do
      nil
    else
      build(spec, get_in(spec, ["components", "schemas", name]), [name | path])
    end
  end

  defp string("date"), do: "2026-01-02"
  # No offset: also exercises the lenient datetime path.
  defp string("date-time"), do: "2026-01-02T03:04:05.0"
  defp string("time"), do: "12:34"
  defp string("uuid"), do: "123e4567-e89b-12d3-a456-426614174000"
  defp string(_), do: "string"
end

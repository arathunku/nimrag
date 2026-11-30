defmodule Nimrag.Codegen.Schema do
  @moduledoc false

  # Renders the source of a Schematic struct module for one schema of an OpenAPI 3 spec.
  #
  # Every field is optional and nullable, and keys the spec does not list are ignored
  # (Schematic only reads the keys of its blueprint). A list item or map value is nullable only
  # when the spec says `"nullable": true`.
  #
  # A date-time field whose key ends in `Local` is a zoneless wall-clock time and is read as a
  # `NaiveDateTime`; any other date-time is a UTC `DateTime`.
  #
  # A schema of a scalar type (string, integer, number, boolean) renders a module with no struct,
  # holding only the schematic of the scalar, so the fields referencing it decode it.

  import Nimrag.Codegen.Source,
    only: [
      bullet: 2,
      description: 1,
      doc_literal: 1,
      enum_note: 1,
      header: 0,
      identifier?: 1,
      literal: 1
    ]

  alias Nimrag.Codegen.Source

  @ref_prefix "#/components/schemas/"
  @schema_name ~r/\A[A-Z][A-Za-z0-9]*\z/
  @scalar_types ["string", "integer", "number", "boolean"]
  # modules named in the generated typespecs
  @reserved_aliases ["Date", "DateTime", "NaiveDateTime", "Schematic", "String", "Time"]

  @doc "The module `prefix` gives the generated schema `name`."
  @spec module_name(module(), String.t()) :: module()
  def module_name(prefix, name), do: Module.concat([prefix, Schemas, name])

  @doc """
  Source of the module of schema `name`, under `prefix`, with `title` naming the API in its docs.

  Raises `ArgumentError` for a schema the generator cannot render, naming it.
  """
  @spec render(map(), String.t(), module(), String.t()) :: String.t()
  def render(spec, name, prefix, title) do
    schema = fetch_schema!(spec, name)

    case schema["type"] do
      type when type in @scalar_types ->
        render_scalar(schema, name, prefix, title)

      "object" ->
        render_struct(spec, schema, name, prefix, title)

      _ ->
        raise ArgumentError,
              "schema #{name} must be an object or a scalar " <>
                "(#{Enum.join(@scalar_types, ", ")}), got type #{inspect(schema["type"])}"
    end
  end

  defp render_scalar(schema, name, prefix, title) do
    {schematic, typespec, []} = resolve(schema, %{})

    source = """
    #{header()}
    defmodule #{literal(module_name(prefix, name))} do
      @moduledoc #{moduledoc(schema, name, title)}
      use Nimrag.Api.Data

      @type t() :: #{typespec}

      @doc false
      @spec schematic() :: Schematic.t()
      def schematic, do: #{schematic}
    end
    """

    Source.format(source)
  end

  defp render_struct(spec, schema, name, prefix, title) do
    fields = schema |> properties!(name) |> Enum.sort() |> Enum.map(&field(&1, spec))
    ensure_unique_names!(name, fields)

    refs = fields |> Enum.flat_map(& &1.refs) |> Enum.uniq() |> Enum.sort()
    ensure_no_shadowing!(name, refs)
    ensure_acyclic!(spec, name)

    source = """
    #{header()}
    defmodule #{literal(module_name(prefix, name))} do
      @moduledoc #{moduledoc(schema, name, title)}
      use Nimrag.Api.Data

    #{Enum.map_join(refs, "\n", &"  alias #{literal(module_name(prefix, &1))}")}

    #{typedoc(fields)}
      @type t() :: %__MODULE__{#{Enum.map_join(fields, ", ", &"#{&1.name}: nil | #{&1.typespec}")}}

      defstruct #{literal(Enum.map(fields, &String.to_atom(&1.name)))}

      @doc false
      @spec schematic() :: Schematic.t()
      def schematic do
        schema(__MODULE__, %{#{Enum.map_join(fields, ", ", &blueprint_entry/1)}})
      end
    end
    """

    Source.format(source)
  end

  defp moduledoc(schema, name, title),
    do: doc_literal(description(schema) || "#{name} from the #{title}.")

  @doc "Sorted names of all schemas in the spec."
  @spec names(map()) :: [String.t()]
  def names(spec), do: spec |> schemas() |> Map.keys() |> Enum.sort()

  @doc "Name of the schema a `$ref` points to. Raises when the spec has no such schema."
  @spec ref_name!(String.t(), map()) :: String.t()
  def ref_name!(ref, spec) do
    with @ref_prefix <> name <- ref,
         true <- Map.has_key?(schemas(spec), name) do
      validate_name!(name)
    else
      _ ->
        raise ArgumentError,
              "unsupported $ref #{inspect(ref)}: " <>
                "expected #{@ref_prefix}<Name> naming a schema in the spec"
    end
  end

  # Schema names are written into the source as aliases, so they must be plain module names.
  defp validate_name!(name) do
    if Regex.match?(@schema_name, name) do
      name
    else
      raise ArgumentError, "cannot use schema name #{inspect(name)} as a module name"
    end
  end

  defp fetch_schema!(spec, name) do
    validate_name!(name)

    case spec |> schemas() |> Map.fetch(name) do
      {:ok, schema} -> schema
      :error -> raise ArgumentError, "the spec has no schema named #{inspect(name)}"
    end
  end

  defp schemas(spec), do: get_in(spec, ["components", "schemas"]) || %{}

  defp field({key, node}, spec) do
    {schematic, typespec, refs} = resolve_field(key, node, spec)

    %{
      key: key,
      name: snake_name!(key),
      schematic: schematic,
      typespec: typespec,
      refs: refs,
      doc: field_doc(node)
    }
  end

  # Garmin's `*Local` date-time fields are the user's wall-clock time without a zone, so reading
  # them as UTC would shift them. The key says so; the spec's format does not.
  defp resolve_field(key, %{"type" => "string", "format" => "date-time"} = node, spec) do
    if String.ends_with?(key, "Local"),
      do: {"naive_datetime()", "NaiveDateTime.t()", []},
      else: resolve(node, spec)
  end

  defp resolve_field(_key, node, spec), do: resolve(node, spec)

  # The module body names these by bare name, so an alias of the same name would capture them.
  defp ensure_no_shadowing!(schema_name, refs) do
    case Enum.find(refs, &(&1 in @reserved_aliases)) do
      nil ->
        :ok

      ref ->
        raise ArgumentError,
              "#{schema_name}: schema #{ref} would be aliased over the #{ref} module " <>
                "the generated code uses"
    end
  end

  defp properties!(schema, name) do
    case Map.get(schema, "properties", %{}) do
      %{} = properties ->
        properties

      other ->
        raise ArgumentError,
              "schema #{name}: properties must be an object, got #{inspect(other)}"
    end
  end

  # `schematic/0` builds the schematic of every referenced schema when it is called (the nested
  # call is eager), so a schema reaching itself would overflow the stack at the first call.
  defp ensure_acyclic!(spec, name) do
    with {:cycle, cycle} <- cycle_through(spec, name, name, [name], MapSet.new([name])) do
      raise ArgumentError,
            "schema #{name} is part of a reference cycle: #{Enum.join(cycle, " -> ")}"
    end
  end

  # {:cycle, names from `target` back to `target` through `current`} or {:none, visited}.
  # `path` is reversed. A schema in `visited` is on the path or was searched in full, so it is
  # never searched again: shared refs cost one visit, not one per path to them.
  defp cycle_through(spec, current, target, path, visited) do
    Enum.reduce_while(direct_refs(spec, current), {:none, visited}, fn ref, {:none, visited} ->
      cond do
        ref == target ->
          {:halt, {:cycle, Enum.reverse([ref | path])}}

        ref in visited ->
          {:cont, {:none, visited}}

        true ->
          case cycle_through(spec, ref, target, [ref | path], MapSet.put(visited, ref)) do
            {:cycle, _} = found -> {:halt, found}
            {:none, _} = none -> {:cont, none}
          end
      end
    end)
  end

  defp direct_refs(spec, name) do
    case schemas(spec)[name] do
      %{"type" => "object", "properties" => %{} = properties} ->
        properties
        |> Map.values()
        |> Enum.flat_map(&elem(resolve(&1, spec), 2))
        |> Enum.uniq()
        |> Enum.sort()

      _ ->
        []
    end
  end

  defp snake_name!(key) do
    name = Macro.underscore(key)

    if identifier?(name) do
      name
    else
      raise ArgumentError, "cannot derive a field name from key #{inspect(key)}"
    end
  end

  defp ensure_unique_names!(schema_name, fields) do
    case Enum.find(Enum.group_by(fields, & &1.name), fn {_, group} -> length(group) > 1 end) do
      nil ->
        :ok

      {name, group} ->
        raise ArgumentError,
              "#{schema_name}: keys #{inspect(Enum.map(group, & &1.key))} all become field #{name}"
    end
  end

  # Returns {schematic source, typespec source, names of referenced schemas}.
  defp resolve(%{"$ref" => ref}, spec), do: ref!(ref, spec)
  defp resolve(%{"allOf" => [%{"$ref" => ref}]}, spec), do: ref!(ref, spec)

  defp resolve(%{"type" => "array"} = node, spec) do
    {schematic, typespec, refs} = resolve_member(Map.get(node, "items", %{}), spec)
    {"list(#{schematic})", "[#{typespec}]", refs}
  end

  defp resolve(%{"type" => "object", "additionalProperties" => additional}, spec) do
    {schematic, typespec, refs} =
      if is_map(additional), do: resolve_member(additional, spec), else: {"any()", "term()", []}

    {"map(keys: str(), values: #{schematic})", "%{optional(String.t()) => #{typespec}}", refs}
  end

  defp resolve(%{"type" => "string", "format" => "date"}, _), do: {"date()", "Date.t()", []}

  defp resolve(%{"type" => "string", "format" => "date-time"}, _),
    do: {"datetime()", "DateTime.t()", []}

  defp resolve(%{"type" => "string", "format" => "time"}, _), do: {"time()", "Time.t()", []}
  defp resolve(%{"type" => "string"}, _), do: {"str()", "String.t()", []}
  defp resolve(%{"type" => "integer"}, _), do: {"int()", "integer()", []}
  defp resolve(%{"type" => "number"}, _), do: {"number()", "number()", []}
  defp resolve(%{"type" => "boolean"}, _), do: {"bool()", "boolean()", []}
  defp resolve(_, _), do: {"any()", "term()", []}

  # A list item or map value honours `"nullable": true`. A field doesn't need to: every field
  # is already nullable, so `field/2` calls resolve/2 directly.
  defp resolve_member(%{"nullable" => true} = node, spec) do
    {schematic, typespec, refs} = resolve(node, spec)
    {"nullable(#{schematic})", "nil | #{typespec}", refs}
  end

  defp resolve_member(node, spec), do: resolve(node, spec)

  defp ref!(ref, spec) do
    name = ref_name!(ref, spec)
    {"#{name}.schematic()", "#{name}.t()", [name]}
  end

  defp blueprint_entry(field) do
    key = "{#{literal(field.key)}, :#{field.name}}"
    "optional(#{key}) => nullable(#{field.schematic})"
  end

  defp field_doc(node) do
    case Enum.reject([description(node), enum_note(node)], &is_nil/1) do
      [] -> nil
      parts -> Enum.join(parts, " ")
    end
  end

  defp typedoc([]), do: ""

  defp typedoc(fields) do
    text = Enum.map_join(fields, "\n", &typedoc_entry/1)
    "  @typedoc #{doc_literal(text)}"
  end

  defp typedoc_entry(%{name: name, doc: doc}), do: bullet("`#{name}`", doc)
end

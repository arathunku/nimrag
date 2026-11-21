defmodule Nimrag.Codegen.Operations do
  @moduledoc false

  # Renders the source of the module holding one typed function and one `_req` function for each
  # operation of an OpenAPI 3 spec that operations.exs names.

  alias Nimrag.Codegen.Schema
  alias Nimrag.Codegen.Source

  @methods ~w(get put post delete patch head options trace)
  @placeholder ~r/\{([^}]+)\}/
  @default_opts "opts \\\\ []"

  @doc """
  Source of the module `prefix` holding the functions `operations` names for the spec, with
  `title` naming the API in its docs. `prefix` with `Client` appended is the client it calls.

  Raises `ArgumentError` when the spec or operations.exs cannot be rendered. The message names the
  operation, except for the raises about a name: operations with the same function name (it names
  the functions), a response `$ref` the spec cannot resolve (it names the `$ref`) and a response
  schema name `Schema.validate_name!/1` refuses (it names the schema).
  """
  @spec render(map(), map(), module(), String.t()) :: String.t()
  def render(spec, operations, prefix, title) do
    spec_operations = spec_operations(spec)
    check!(spec_operations, operations)

    functions =
      operations
      |> Enum.map(fn {key, config} -> build!(key, config, spec_operations[key], spec, prefix) end)
      |> Enum.sort_by(& &1.name)

    ensure_unique_names!(functions)

    source = """
    #{Source.header()}
    defmodule #{Source.literal(prefix)} do
      @moduledoc #{Source.doc_literal(moduledoc(title))}

      alias Nimrag.Api
      alias #{Source.literal(Module.concat(prefix, Client))}

    #{Enum.map_join(functions, "\n", &function_source/1)}
    end
    """

    Source.format(source)
  end

  defp moduledoc(title) do
    String.trim("""
    #{title} operations, generated from the spec.

    Each typed function has a `_req` twin returning the raw `Req.Response`. Both take the query
    parameters that are not positional arguments as `opts`, and raise on an unknown option.
    """)
  end

  defp spec_operations(spec) do
    for {path, item} <- Map.get(spec, "paths", %{}),
        {method, operation} <- item,
        method in @methods,
        into: %{},
        do: {{method, path}, operation}
  end

  defp check!(spec_operations, operations) do
    in_spec = spec_operations |> Map.keys() |> Enum.sort()
    in_file = operations |> Map.keys() |> Enum.sort()

    listings =
      Enum.reject(
        [
          listing("operations in the spec but missing from operations.exs", in_spec -- in_file),
          listing("operations in operations.exs but missing from the spec", in_file -- in_spec)
        ],
        &is_nil/1
      )

    methods =
      for {method, _} = key <- Enum.uniq(in_spec ++ in_file),
          method != "get",
          do: "#{label(key)}: only get operations are supported"

    args =
      for key <- in_file,
          operation = spec_operations[key],
          problem <- arg_problems(key, operation, operations[key]),
          do: problem

    case listings ++ methods ++ args do
      [] -> :ok
      problems -> raise ArgumentError, Enum.join(problems, "\n")
    end
  end

  defp listing(_title, []), do: nil
  defp listing(title, keys), do: "#{title}: #{Enum.map_join(keys, ", ", &label/1)}"

  defp label({method, path}), do: "#{method} #{path}"

  defp arg_problems(key, operation, config) do
    case {config[:name], config[:args]} do
      {name, args} when is_atom(name) and not is_nil(name) and is_list(args) ->
        {_, path} = key

        name_problems(key, name) ++ arg_problems(key, operation, args, placeholders(path))

      _ ->
        ["#{label(key)}: expected [name: atom, args: list of param names]"]
    end
  end

  defp name_problems(key, name) do
    if Source.identifier?(Atom.to_string(name)),
      do: [],
      else: ["#{label(key)}: name #{inspect(name)} is not an identifier"]
  end

  defp arg_problems(key, operation, args, placeholders) do
    params = parameters!(key, operation)
    declared = Enum.map(params, & &1["name"])
    off_url = for %{"in" => "path", "name" => name} <- params, name not in placeholders, do: name
    missing = placeholders -- args
    repeated = Enum.uniq(args -- Enum.uniq(args))

    order =
      if missing == [] and Enum.take(args, length(placeholders)) != placeholders,
        do: [
          "#{label(key)}: args must start with the path params in path order, " <>
            inspect(placeholders)
        ],
        else: []

    for(arg <- repeated, do: ~s(#{label(key)}: #{inspect(arg)} is in args more than once)) ++
      for(
        arg <- Enum.uniq(args) -- declared,
        do: ~s(#{label(key)}: #{inspect(arg)} is not a parameter)
      ) ++
      for(name <- missing, do: ~s(#{label(key)}: path param #{inspect(name)} is not in args)) ++
      for(name <- off_url, do: ~s(#{label(key)}: path param #{inspect(name)} is not in the URL)) ++
      order
  end

  defp placeholders(path),
    do: @placeholder |> Regex.scan(path, capture: :all_but_first) |> List.flatten()

  defp build!({"get", path} = key, config, operation, spec, prefix) do
    params = for param <- Map.get(operation, "parameters", []), do: param!(key, param)

    ensure_valid_vars!(key, params)
    args = Enum.map(config[:args], fn name -> Enum.find(params, &(&1.name == name)) end)

    %{
      name: Atom.to_string(config[:name]),
      path: path,
      operation: operation,
      args: args,
      opts: Enum.filter(params, &(&1.in == "query" and &1 not in args)),
      response: response!(operation, spec, key, prefix),
      no_content?: Map.has_key?(Map.get(operation, "responses", %{}), "204")
    }
  end

  # A `$ref` to components.parameters is refused rather than resolved: the spec has none.
  defp parameters!(key, operation) do
    for param <- Map.get(operation, "parameters", []) do
      case param do
        %{"$ref" => ref} ->
          raise ArgumentError,
                "#{label(key)}: parameter $ref #{inspect(ref)} is not supported, " <>
                  "write the parameter inline"

        param ->
          param
      end
    end
  end

  defp param!(key, %{"name" => name, "in" => location}) when location not in ["path", "query"] do
    raise ArgumentError,
          "#{label(key)}: param #{inspect(name)} is in #{location}, only path and query " <>
            "params are supported"
  end

  defp param!(_key, %{"name" => name, "in" => location} = param) do
    schema = Map.get(param, "schema", %{})

    %{
      name: name,
      var: Macro.underscore(name),
      in: location,
      schema: schema,
      doc:
        Enum.join(
          Enum.reject([Source.description(param), Source.enum_note(schema)], &is_nil/1),
          " "
        )
    }
  end

  defp param!(key, param) do
    raise ArgumentError,
          "#{label(key)}: parameter #{inspect(param)} needs a name and an in"
  end

  defp ensure_valid_vars!(key, params) do
    with %{name: name, var: var} <- Enum.find(params, &(not Source.identifier?(&1.var))) do
      raise ArgumentError,
            "#{label(key)}: param #{inspect(name)} becomes #{inspect(var)}, which is not an " <>
              "identifier (lowercase letters, digits and underscores, starting with a " <>
              "lowercase letter)"
    end

    clash =
      params
      |> Enum.group_by(& &1.var)
      |> Enum.find(fn {var, group} -> length(group) > 1 or var in ["client", "opts"] end)

    with {var, group} <- clash do
      raise ArgumentError,
            "#{label(key)}: #{inspect(Enum.map(group, & &1.name))} cannot become the argument " <>
              "#{var} (names must be unique, client and opts are taken)"
    end
  end

  defp ensure_unique_names!(functions) do
    names = Enum.flat_map(functions, &[&1.name, &1.name <> "_req"])

    case Enum.uniq(names -- Enum.uniq(names)) do
      [] -> :ok
      dup -> raise ArgumentError, "operations with the same name: #{Enum.join(dup, ", ")}"
    end
  end

  # {:one | :list, schema module} for a JSON response, :binary for a file.
  defp response!(operation, spec, key, prefix) do
    case get_in(operation, ["responses", "200", "content"]) do
      %{} = content when map_size(content) == 1 ->
        [media] = Map.values(content)

        case Map.get(media, "schema") do
          nil ->
            :binary

          %{"$ref" => ref} ->
            {:one, schema_module(ref, spec, prefix)}

          %{"type" => "array", "items" => %{"$ref" => ref}} ->
            {:list, schema_module(ref, spec, prefix)}

          _ ->
            unsupported!(key)
        end

      _ ->
        unsupported!(key)
    end
  end

  defp schema_module(ref, spec, prefix),
    do: Schema.module_name(prefix, Schema.ref_name!(ref, spec))

  @spec unsupported!({String.t(), String.t()}) :: no_return()
  defp unsupported!(key) do
    raise ArgumentError,
          "#{label(key)}: unsupported 200 response, expected a $ref, an array of $ref or a file"
  end

  defp function_source(f) do
    vars = Enum.map(f.args, & &1.var)
    arity = length(vars) + 2
    signature = Enum.join(["client" | vars] ++ [@default_opts], ", ")
    call = Enum.join(["client" | vars] ++ ["opts"], ", ")
    types = Enum.join(["Client.t()" | Enum.map(f.args, &typespec/1)] ++ ["keyword()"], ", ")
    req_doc = "Like `#{f.name}/#{arity}`, but returns the raw `Req.Response` without decoding it."

    """
      @doc #{Source.doc_literal(doc(f))}
      @spec #{f.name}(#{types}) :: {:ok, #{data_type(f)}, Client.t()} | {:error, term()}
      def #{f.name}(#{signature}) do
        #{typed_body(f, call)}
      end

      @doc #{Source.doc_literal(req_doc)}
      @spec #{f.name}_req(#{types}) :: {:ok, Req.Response.t(), Client.t()} | {:error, term()}
      def #{f.name}_req(#{signature}) do
        Api.get(client, #{request_options(f)})
      end
    """
  end

  defp typed_body(f, call) do
    case f.response do
      :binary ->
        """
        case #{f.name}_req(#{call}) do
          {:ok, %Req.Response{status: 200, body: body}, client} -> {:ok, body, client}
          {:ok, %Req.Response{} = resp, _client} -> {:error, resp}
          {:error, error} -> {:error, error}
        end
        """

      {_, module} ->
        "#{f.name}_req(#{call}) |> Api.response_as_data(#{Source.literal(module)})"
    end
  end

  # A 204 means no data. `Api.response_as_data/2` returns nil for it, a binary is an error.
  defp data_type(%{response: :binary}), do: "binary()"
  defp data_type(%{response: {:one, module}} = f), do: nullable("#{Source.literal(module)}.t()", f)

  defp data_type(%{response: {:list, module}} = f),
    do: nullable("[#{Source.literal(module)}.t()]", f)

  defp nullable(type, %{no_content?: true}), do: type <> " | nil"
  defp nullable(type, _f), do: type

  defp request_options(f) do
    path = Regex.replace(@placeholder, f.path, fn _, name -> ":" <> Macro.underscore(name) end)

    path_params =
      for name <- placeholders(f.path) do
        var = Macro.underscore(name)
        "#{var}: Api.path_value(#{var})"
      end

    positional = for %{in: "query"} = arg <- f.args, do: arg
    values = Enum.map_join(positional, ", ", &"#{&1.var}: #{&1.var}")

    query =
      Enum.reject(
        [
          positional != [] && "Api.query([#{values}], #{query_names(positional)})",
          "Api.query(opts, #{query_names(f.opts)})"
        ],
        &(&1 == false)
      )

    Enum.join(
      Enum.reject(
        [
          "url: #{Source.literal(path)}",
          path_params != [] && "path_params: [#{Enum.join(path_params, ", ")}]",
          "params: #{Enum.join(query, " ++ ")}"
        ],
        &(&1 == false)
      ),
      ", "
    )
  end

  # Source of the keyword list mapping each variable to the name of its query param.
  defp query_names(params),
    do: Source.literal(for p <- params, do: {String.to_atom(p.var), p.name})

  defp typespec(%{in: "path", schema: %{"type" => "integer"}}), do: "integer() | String.t()"
  defp typespec(%{schema: %{"type" => "string"}}), do: "Date.t() | String.t()"
  defp typespec(%{schema: %{"type" => "integer"}}), do: "integer()"
  defp typespec(_), do: "term()"

  defp doc(f) do
    sections = [
      "`GET #{f.path}`",
      Source.text(f.operation["summary"]),
      Source.description(f.operation),
      section("Arguments", f.args, & &1.var),
      section("Options", f.opts, &":#{&1.var}")
    ]

    sections |> Enum.reject(&is_nil/1) |> Enum.join("\n\n")
  end

  defp section(_title, [], _name), do: nil

  defp section(title, params, name) do
    bullets =
      Enum.map_join(params, "\n", fn param ->
        doc = if param.doc == "", do: nil, else: param.doc
        Source.bullet("`#{name.(param)}` (#{type_label(param.schema)})", doc)
      end)

    "## #{title}\n\n#{bullets}"
  end

  defp type_label(%{"type" => "array"} = schema),
    do: "list of " <> type_label(Map.get(schema, "items", %{}))

  defp type_label(%{"format" => "date"}), do: "date"
  defp type_label(%{"type" => type}), do: type
  defp type_label(_), do: "term"
end

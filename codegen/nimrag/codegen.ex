defmodule Nimrag.Codegen do
  @moduledoc false

  # Generates the files of an API from its OpenAPI spec and its operations.exs.

  alias Nimrag.Codegen.Operations
  alias Nimrag.Codegen.Schema

  @type target :: %{
          optional(:source_url) => String.t(),
          :spec => String.t(),
          :operations => String.t(),
          optional(:overrides) => String.t(),
          :prefix => module(),
          :title => String.t(),
          :module_path => String.t(),
          :schemas_dir => String.t()
        }

  @doc """
  The `{name, target}` that the arguments of a mix task name. Raises `Mix.Error` for a missing
  or unknown name, with `usage` and the known names in the message.
  """
  @spec fetch_target!([String.t()], String.t()) :: {String.t(), target()}
  def fetch_target!(args, usage) do
    targets = targets()
    known = targets |> Map.keys() |> Enum.sort() |> Enum.join(", ")

    case args do
      [name] ->
        case Map.fetch(targets, name) do
          {:ok, target} -> {name, target}
          :error -> Mix.raise("unknown target #{inspect(name)}, known targets: #{known}")
        end

      _ ->
        Mix.raise("usage: #{usage}, known targets: #{known}")
    end
  end

  @doc "The APIs the generator knows, by the name the mix tasks take."
  @spec targets() :: %{String.t() => target()}
  def targets do
    %{
      "personal" => %{
        source_url: "https://developer.garmin.com/gc-developer-program/personal/swagger-docs/",
        spec: "priv/specs/personal/openapi.json",
        operations: "priv/specs/personal/operations.exs",
        overrides: "priv/specs/personal/overrides.exs",
        prefix: Nimrag.Personal,
        title: "Garmin Personal API",
        module_path: "lib/nimrag/personal.ex",
        schemas_dir: "lib/nimrag/personal/schemas"
      }
    }
  end

  @doc """
  The spec of the target: its JSON with the target's overrides applied in order.

  An overrides file evaluates to a list of `{path, change}`, `path` being the list of keys
  leading into the spec and `change` either `{:replace, value}` or `:delete`. It is how a bug of
  the upstream spec is fixed, so it survives fetching the spec again. Raises `ArgumentError` for
  a path the spec does not have: that override is stale. A `{:replace, value}` of a path that
  still exists is applied without notice, so it needs its own test that the bug is still there.
  """
  @spec load_spec(target()) :: map()
  def load_spec(target) do
    spec = target.spec |> File.read!() |> Jason.decode!()

    case target do
      %{overrides: file} ->
        {overrides, _binding} = Code.eval_file(file)
        Enum.reduce(overrides, spec, &override/2)

      _ ->
        spec
    end
  end

  defp override({path, change}, spec) do
    if !path?(spec, path) do
      raise ArgumentError, "override of #{inspect(path)}: the spec has no such path"
    end

    case change do
      {:replace, value} -> put_in(spec, path, value)
      :delete -> spec |> pop_in(path) |> elem(1)
    end
  end

  defp path?(_value, []), do: true

  defp path?(%{} = map, [key | rest]) do
    case Map.fetch(map, key) do
      {:ok, value} -> path?(value, rest)
      :error -> false
    end
  end

  defp path?(_value, _path), do: false

  @doc "Source of every generated file as `{path, source}`, sorted by path."
  @spec generate(target()) :: [{String.t(), String.t()}]
  def generate(%{prefix: prefix, title: title} = target) do
    spec = load_spec(target)
    {operations, _binding} = Code.eval_file(target.operations)

    schema_paths =
      Map.new(
        Schema.names(spec),
        &{&1, Path.join(target.schemas_dir, Macro.underscore(&1) <> ".ex")}
      )

    ensure_unique_paths!(schema_paths)

    Enum.sort_by(
      [
        {target.module_path, Operations.render(spec, operations, prefix, title)}
        | for(
            {name, path} <- schema_paths,
            do: {path, Schema.render(spec, name, prefix, title)}
          )
      ],
      &elem(&1, 0)
    )
  end

  defp ensure_unique_paths!(schema_paths) do
    clash =
      schema_paths
      |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))
      |> Enum.find(fn {_path, names} -> length(names) > 1 end)

    with {path, names} <- clash do
      raise ArgumentError,
            "schemas #{inspect(Enum.sort(names))} all become the file #{path}"
    end
  end
end

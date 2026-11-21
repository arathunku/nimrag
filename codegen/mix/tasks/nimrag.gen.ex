defmodule Mix.Tasks.Nimrag.Gen do
  @shortdoc "Generates an API's modules from its OpenAPI spec"

  @moduledoc """
  Generates the modules of an API from its OpenAPI spec and its operations file.

      mix nimrag.gen <target>
      mix nimrag.gen <target> --check

  Without `--check` it writes every generated file, and deletes the files of the target's
  schemas directory that carry the generated header but are no longer produced. Files without
  the header are left alone.

  With `--check` it writes nothing. It fails, listing the paths, when a generated file differs
  or is missing, or when a stale generated file would be deleted.

  Targets are listed in `Nimrag.Codegen.targets/0`.
  """

  use Mix.Task

  alias Nimrag.Codegen
  alias Nimrag.Codegen.Source

  @type report :: %{
          written: [String.t()],
          unchanged: [String.t()],
          deleted: [String.t()]
        }

  @impl Mix.Task
  def run(argv) do
    {opts, args} = OptionParser.parse!(argv, strict: [check: :boolean])
    {name, target} = Codegen.fetch_target!(args, "mix nimrag.gen <target> [--check]")

    run_target(name, target, Keyword.get(opts, :check, false))
  end

  @doc """
  Syncs `target` and reports to the shell. With `check?: true` it raises when anything is stale.
  """
  @spec run_target(String.t(), Codegen.target(), boolean()) :: :ok
  def run_target(name, target, check?) do
    report = sync(target, check?: check?)

    cond do
      not check? ->
        Mix.shell().info(
          "#{name}: #{length(report.written)} written, #{length(report.unchanged)} " <>
            "unchanged, #{length(report.deleted)} deleted"
        )

      report.written == [] and report.deleted == [] ->
        Mix.shell().info("#{name}: generated files are up to date, ok")

      true ->
        Mix.raise("""
        #{name}: generated files are stale, run `mix nimrag.gen #{name}`.
        To write or rewrite:
        #{paths(report.written)}
        To delete:
        #{paths(report.deleted)}\
        """)
    end
  end

  @doc """
  Syncs the files of `target` with `Nimrag.Codegen.generate/1`.

  Returns the paths written (or, with `check?: true`, the ones that would be), the unchanged
  ones, and the stale generated schema files deleted (or that would be).
  """
  @spec sync(Codegen.target(), check?: boolean()) :: report()
  def sync(target, check?: check?) do
    generated = Codegen.generate(target)

    {same, written} =
      Enum.split_with(generated, fn {path, source} -> File.read(path) == {:ok, source} end)

    deleted = stale_paths(target.schemas_dir, paths_of(generated))

    if !check? do
      for {path, source} <- written do
        File.mkdir_p!(Path.dirname(path))
        File.write!(path, source)
      end

      Enum.each(deleted, &File.rm!/1)
    end

    %{written: paths_of(written), unchanged: paths_of(same), deleted: deleted}
  end

  defp paths_of(files), do: Enum.map(files, &elem(&1, 0))

  defp paths(paths),
    do: if(paths == [], do: "  (none)", else: Enum.map_join(paths, "\n", &"  #{&1}"))

  defp stale_paths(dir, generated) do
    dir
    |> Path.join("*.ex")
    |> Path.wildcard()
    |> Enum.reject(&(&1 in generated))
    |> Enum.filter(&generated_file?/1)
  end

  defp generated_file?(path) do
    [first_line | _] = path |> File.read!() |> String.split("\n", parts: 2)
    first_line == Source.header()
  end
end

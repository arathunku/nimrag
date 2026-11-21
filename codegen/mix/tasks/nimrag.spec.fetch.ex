defmodule Mix.Tasks.Nimrag.Spec.Fetch do
  @shortdoc "Refreshes an API's OpenAPI spec from its published swagger page"

  @moduledoc """
  Downloads the OpenAPI spec of an API from its swagger docs page and overwrites the target's
  spec file with it.

      mix nimrag.spec.fetch <target>

  The spec is written as pretty JSON with keys sorted recursively and a trailing newline, so
  fetching an unchanged spec leaves no diff. Run `mix nimrag.gen <target>` afterwards and review
  the diff.

  Targets are listed in `Nimrag.Codegen.targets/0`.
  """

  use Mix.Task

  alias Nimrag.Codegen
  alias Nimrag.Codegen.SpecFetch

  @requirements ["app.start"]

  @impl Mix.Task
  def run(argv) do
    {[], args} = OptionParser.parse!(argv, strict: [])
    {name, target} = Codegen.fetch_target!(args, "mix nimrag.spec.fetch <target>")

    run_target(name, target, [])
  end

  @doc """
  Fetches the spec of `target` from its `source_url` and writes it to the target's spec file.
  `req_options` are passed to every `Req` request.
  """
  @spec run_target(String.t(), Codegen.target(), keyword()) :: :ok
  def run_target(name, %{source_url: source_url, spec: path}, req_options) do
    html = get!(source_url, req_options)

    spec =
      html
      |> SpecFetch.bundle_url(source_url)
      |> get!(req_options)
      |> SpecFetch.extract_spec()

    File.mkdir_p!(Path.dirname(path))
    File.write!(path, SpecFetch.encode(spec))

    Mix.shell().info("#{name}: wrote #{path}\nrun mix nimrag.gen #{name} and review the diff")
  end

  def run_target(name, _target, _req_options), do: Mix.raise("#{name} has no source_url")

  defp get!(url, req_options) do
    case Req.get!(url, req_options) do
      %{status: 200, body: body} -> body
      %{status: status} -> Mix.raise("GET #{url} answered #{status}, expected 200")
    end
  end
end

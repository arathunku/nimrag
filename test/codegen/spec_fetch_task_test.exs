defmodule Mix.Tasks.Nimrag.Spec.FetchTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Mix.Tasks.Nimrag.Spec.Fetch
  alias Nimrag.Codegen

  @moduletag :tmp_dir

  @source_url "https://example.test/gc-developer-program/personal/swagger-docs/"
  @script "/component---src-pages-gc-developer-program-personal-swagger-docs-js-abc123.js"
  @bundle ~S|x=1;JSON.parse('{"openapi":"3.0.1","paths":{"/b":{},"/a":{}}}');y=2|

  setup %{tmp_dir: dir} do
    plug = {Req.Test, __MODULE__}
    target = %{spec: Path.join(dir, "specs/openapi.json"), source_url: @source_url}

    {:ok, target: target, req_options: [plug: plug, retry: false]}
  end

  defp stub_site(bundle_status \\ 200) do
    Req.Test.stub(__MODULE__, fn conn ->
      case conn.request_path do
        "/gc-developer-program/personal/swagger-docs/" ->
          Plug.Conn.send_resp(conn, 200, ~s(<script src="#{@script}"></script>))

        @script ->
          Plug.Conn.send_resp(conn, bundle_status, @bundle)
      end
    end)
  end

  describe "run_target/3" do
    test "writes the encoded spec and hints at the next step", ctx do
      stub_site()

      output =
        capture_io(fn ->
          assert :ok = Fetch.run_target("t", ctx.target, ctx.req_options)
        end)

      expected =
        Codegen.SpecFetch.encode(%{"openapi" => "3.0.1", "paths" => %{"/a" => %{}, "/b" => %{}}})

      assert File.read!(ctx.target.spec) == expected
      assert output =~ "t: wrote #{ctx.target.spec}"
      assert output =~ "run mix nimrag.gen t and review the diff"
    end

    test "raises on a failing download, writing nothing", ctx do
      stub_site(404)

      error =
        assert_raise Mix.Error, fn -> Fetch.run_target("t", ctx.target, ctx.req_options) end

      assert error.message =~ "#{@source_url |> URI.merge(@script) |> URI.to_string()}"
      assert error.message =~ "404"
      refute File.exists?(ctx.target.spec)
    end

    test "raises for a target without a source url", ctx do
      error =
        assert_raise Mix.Error, fn ->
          Fetch.run_target("t", Map.delete(ctx.target, :source_url), ctx.req_options)
        end

      assert error.message =~ "t has no source_url"
    end
  end

  describe "run/1" do
    test "an unknown target raises, listing the known ones" do
      assert_raise Mix.Error, ~r/unknown target "nope".*personal/s, fn -> Fetch.run(["nope"]) end
    end

    test "a missing target raises, listing the known ones" do
      assert_raise Mix.Error, ~r/usage.*personal/s, fn -> Fetch.run([]) end
    end

    test "an unknown flag raises" do
      assert_raise OptionParser.ParseError, fn -> Fetch.run(["personal", "--bogus"]) end
    end
  end
end

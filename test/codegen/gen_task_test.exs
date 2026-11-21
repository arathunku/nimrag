defmodule Mix.Tasks.Nimrag.GenTest do
  use ExUnit.Case, async: true

  import ExUnit.CaptureIO

  alias Mix.Tasks.Nimrag.Gen
  alias Nimrag.Codegen
  alias Nimrag.Codegen.Source

  @moduletag :tmp_dir

  @spec_map %{
    "components" => %{
      "schemas" => %{
        "Thing" => %{"type" => "object", "properties" => %{"name" => %{"type" => "string"}}},
        "Other" => %{"type" => "object", "properties" => %{"size" => %{"type" => "integer"}}}
      }
    },
    "paths" => %{
      "/things" => %{
        "get" => %{
          "responses" => %{
            "200" => %{
              "content" => %{
                "application/json" => %{
                  "schema" => %{
                    "type" => "array",
                    "items" => %{"$ref" => "#/components/schemas/Thing"}
                  }
                }
              }
            }
          }
        }
      }
    }
  }

  @operations %{{"get", "/things"} => [name: :things, args: []]}

  setup %{tmp_dir: dir} do
    spec = Path.join(dir, "openapi.json")
    operations = Path.join(dir, "operations.exs")
    File.write!(spec, Jason.encode!(@spec_map))
    File.write!(operations, inspect(@operations))

    target = %{
      spec: spec,
      operations: operations,
      prefix: Nimrag.Gen.TestApi,
      title: "Garmin Test API",
      module_path: Path.join(dir, "out/test_api.ex"),
      schemas_dir: Path.join(dir, "out/test_api/schemas")
    }

    {:ok, target: target}
  end

  defp schema_files(dir),
    do: dir |> Path.join("*.ex") |> Path.wildcard() |> Enum.map(&Path.basename/1)

  describe "sync/2 without check" do
    test "writes every generated file and reports them", %{target: target} do
      expected = Codegen.generate(target)

      assert %{written: written, unchanged: [], deleted: []} = Gen.sync(target, check?: false)
      assert written == Enum.map(expected, &elem(&1, 0))

      for {path, source} <- expected, do: assert(File.read!(path) == source)
      assert schema_files(target.schemas_dir) == ["other.ex", "thing.ex"]
    end

    test "a second run leaves everything unchanged", %{target: target} do
      Gen.sync(target, check?: false)

      assert %{written: [], unchanged: [_, _, _], deleted: []} = Gen.sync(target, check?: false)
    end

    test "deletes a stale generated schema file", %{target: %{schemas_dir: dir} = target} do
      Gen.sync(target, check?: false)
      stale = Path.join(dir, "gone.ex")
      File.write!(stale, Source.header() <> "\ndefmodule Gone do\nend\n")

      assert %{deleted: [^stale]} = Gen.sync(target, check?: false)
      refute File.exists?(stale)
    end

    test "leaves a file without the generated header alone", %{
      target: %{schemas_dir: dir} = target
    } do
      Gen.sync(target, check?: false)
      manual = Path.join(dir, "manual.ex")
      File.write!(manual, "defmodule Manual do\nend\n")

      assert %{deleted: []} = Gen.sync(target, check?: false)
      assert File.exists?(manual)
    end
  end

  describe "sync/2 with check" do
    test "reports every file as to write, and writes nothing", %{target: target} do
      assert %{written: [_, _, _], unchanged: [], deleted: []} = Gen.sync(target, check?: true)
      refute File.exists?(target.module_path)
      refute File.exists?(target.schemas_dir)
    end

    test "reports nothing after a write", %{target: target} do
      Gen.sync(target, check?: false)

      assert %{written: [], unchanged: [_, _, _], deleted: []} = Gen.sync(target, check?: true)
    end

    test "reports an edited generated file and leaves it",
         %{target: %{schemas_dir: dir} = target} do
      Gen.sync(target, check?: false)
      edited = Path.join(dir, "thing.ex")
      File.write!(edited, File.read!(edited) <> "# edit\n")

      assert %{written: [^edited]} = Gen.sync(target, check?: true)
      assert File.read!(edited) =~ "# edit"
    end

    test "reports a stale schema file and keeps it", %{target: %{schemas_dir: dir} = target} do
      Gen.sync(target, check?: false)
      stale = Path.join(dir, "gone.ex")
      File.write!(stale, Source.header() <> "\ndefmodule Gone do\nend\n")

      assert %{deleted: [^stale]} = Gen.sync(target, check?: true)
      assert File.exists?(stale)
    end
  end

  describe "run_target/3" do
    test "without check, writes and prints the counts", %{target: target} do
      output = capture_io(fn -> assert :ok = Gen.run_target("t", target, false) end)

      assert output =~ "t: 3 written, 0 unchanged, 0 deleted"
      assert File.exists?(target.module_path)
    end

    test "with check, is ok on clean output", %{target: target} do
      Gen.sync(target, check?: false)
      output = capture_io(fn -> assert :ok = Gen.run_target("t", target, true) end)

      assert output =~ "up to date, ok"
    end

    test "with check, raises listing an edited file", %{target: %{schemas_dir: dir} = target} do
      Gen.sync(target, check?: false)
      edited = Path.join(dir, "thing.ex")
      File.write!(edited, File.read!(edited) <> "# edit\n")

      error = assert_raise Mix.Error, fn -> Gen.run_target("t", target, true) end
      assert error.message =~ "mix nimrag.gen t"
      assert error.message =~ "To write or rewrite:\n  #{edited}"
    end

    test "with check, raises listing a stale file", %{target: %{schemas_dir: dir} = target} do
      Gen.sync(target, check?: false)
      stale = Path.join(dir, "gone.ex")
      File.write!(stale, Source.header() <> "\ndefmodule Gone do\nend\n")

      error = assert_raise Mix.Error, fn -> Gen.run_target("t", target, true) end
      assert error.message =~ "To delete:\n  #{stale}"
    end
  end

  describe "run/1" do
    test "an unknown target raises, listing the known ones" do
      assert_raise Mix.Error, ~r/unknown target "nope".*personal/s, fn -> Gen.run(["nope"]) end
    end

    test "a missing target raises, listing the known ones" do
      assert_raise Mix.Error, ~r/usage.*personal/s, fn -> Gen.run([]) end
    end

    test "an unknown flag raises" do
      assert_raise OptionParser.ParseError, fn -> Gen.run(["personal", "--bogus"]) end
    end

    test "--check passes on the committed personal output" do
      output = capture_io(fn -> assert :ok = Gen.run(["personal", "--check"]) end)

      assert output =~ "ok"
    end
  end
end

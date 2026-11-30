defmodule Nimrag.CodegenTest do
  use ExUnit.Case, async: true

  alias Nimrag.Codegen
  alias Nimrag.Codegen.Schema

  @moduletag :tmp_dir

  defp ok_op(parameters) do
    %{
      "parameters" => parameters,
      "responses" => %{
        "200" => %{
          "content" => %{
            "application/json" => %{"schema" => %{"$ref" => "#/components/schemas/Thing"}}
          }
        }
      }
    }
  end

  defp day_param, do: %{"name" => "day", "in" => "path", "schema" => %{"type" => "string"}}

  # Writes a spec and operations file, returns the target.
  defp target(dir, paths, operations, schemas \\ %{"Thing" => %{"type" => "object"}}) do
    spec = %{"components" => %{"schemas" => schemas}, "paths" => paths}
    File.write!(Path.join(dir, "spec.json"), Jason.encode!(spec))
    File.write!(Path.join(dir, "operations.exs"), inspect(operations))

    %{
      spec: Path.join(dir, "spec.json"),
      operations: Path.join(dir, "operations.exs"),
      prefix: Module.concat(__MODULE__, "P#{System.unique_integer([:positive])}"),
      title: "Garmin Test API",
      module_path: "lib/x.ex",
      schemas_dir: "lib/x/schemas"
    }
  end

  defp paths(op \\ ok_op([day_param()])), do: %{"/a/{day}" => %{"get" => op}}

  describe "documentation" do
    test "every public function of the codegen modules and the spec sample has a @doc" do
      modules = [
        Codegen,
        Nimrag.Codegen.Operations,
        Schema,
        Nimrag.Codegen.Source,
        Nimrag.Codegen.SpecFetch,
        Nimrag.SpecSample
      ]

      undocumented =
        for module <- modules,
            {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(module),
            {{:function, name, arity}, _, _, :none, _} <- docs,
            do: "#{inspect(module)}.#{name}/#{arity}"

      assert undocumented == []
    end

    test "every public function of a generated schema module has a @doc" do
      {:docs_v1, _, _, _, _, _, docs} = Code.fetch_docs(Nimrag.Personal.Schemas.DailySleepDTO)

      undocumented = for {{:function, name, arity}, _, _, :none, _} <- docs, do: {name, arity}

      assert undocumented == []
    end
  end

  describe "generate/1" do
    test "returns the module and one file per schema, sorted by path", %{tmp_dir: dir} do
      schemas = %{"Thing" => %{"type" => "object"}, "Unused" => %{"type" => "object"}}
      operations = %{{"get", "/a/{day}"} => [name: :a, args: ["day"]]}

      files = Codegen.generate(target(dir, paths(), operations, schemas))

      assert Enum.map(files, &elem(&1, 0)) == [
               "lib/x.ex",
               "lib/x/schemas/thing.ex",
               "lib/x/schemas/unused.ex"
             ]
    end

    test "raises for an operation the file does not list", %{tmp_dir: dir} do
      target = target(dir, paths(), %{})

      assert_raise ArgumentError, ~r{missing from operations.exs.*get /a/\{day\}}s, fn ->
        Codegen.generate(target)
      end
    end

    test "raises for an entry the spec does not have", %{tmp_dir: dir} do
      operations = %{
        {"get", "/a/{day}"} => [name: :a, args: ["day"]],
        {"get", "/gone"} => [name: :gone, args: []]
      }

      assert_raise ArgumentError, ~r{missing from the spec.*get /gone}s, fn ->
        Codegen.generate(target(dir, paths(), operations))
      end
    end

    test "raises for an arg that is not a param of the operation", %{tmp_dir: dir} do
      operations = %{{"get", "/a/{day}"} => [name: :a, args: ["day", "nope"]]}

      assert_raise ArgumentError, ~r{get /a/\{day\}.*"nope" is not a parameter}s, fn ->
        Codegen.generate(target(dir, paths(), operations))
      end
    end

    test "raises for a path param missing from args", %{tmp_dir: dir} do
      operations = %{{"get", "/a/{day}"} => [name: :a, args: []]}

      assert_raise ArgumentError, ~r{get /a/\{day\}.*path param "day" is not in args}s, fn ->
        Codegen.generate(target(dir, paths(), operations))
      end
    end

    test "raises for schemas that refer to each other", %{tmp_dir: dir} do
      ref = fn name ->
        %{
          "type" => "object",
          "properties" => %{"x" => %{"$ref" => "#/components/schemas/#{name}"}}
        }
      end

      target = target(dir, %{}, %{}, %{"A" => ref.("B"), "B" => ref.("A")})

      assert_raise ArgumentError, ~r/A -> B -> A/, fn -> Codegen.generate(target) end
    end

    test "raises when two schema names give the same file name", %{tmp_dir: dir} do
      schemas = %{"FooDTO" => %{"type" => "object"}, "FooDto" => %{"type" => "object"}}
      target = target(dir, %{}, %{}, schemas)

      assert_raise ArgumentError, ~r/FooDTO.*FooDto.*foo_dto.ex/s, fn ->
        Codegen.generate(target)
      end
    end
  end

  describe "load_spec/1" do
    @schemas %{
      "Thing" => %{"type" => "object", "description" => "Original", "example" => "bad"},
      "Other" => %{"type" => "object"}
    }

    defp with_overrides(target, dir, overrides) do
      File.write!(Path.join(dir, "overrides.exs"), inspect(overrides))
      Map.put(target, :overrides, Path.join(dir, "overrides.exs"))
    end

    defp thing(spec), do: spec["components"]["schemas"]["Thing"]

    test "is the JSON of the spec when the target has no overrides", %{tmp_dir: dir} do
      target = target(dir, paths(), %{}, @schemas)

      refute Map.has_key?(target, :overrides)
      assert Codegen.load_spec(target) == target.spec |> File.read!() |> Jason.decode!()
    end

    test "applies nothing for an empty list", %{tmp_dir: dir} do
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, [])

      assert thing(Codegen.load_spec(target)) == @schemas["Thing"]
    end

    test ":replace sets the value at the path, :delete removes it", %{tmp_dir: dir} do
      overrides = [
        {["components", "schemas", "Thing"], {:replace, %{"type" => "string"}}},
        {["components", "schemas", "Other"], :delete}
      ]

      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)
      spec = Codegen.load_spec(target)

      assert thing(spec) == %{"type" => "string"}
      assert Map.keys(spec["components"]["schemas"]) == ["Thing"]
    end

    test "a nested key can be deleted", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Thing", "example"], :delete}]
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert thing(Codegen.load_spec(target)) == %{"type" => "object", "description" => "Original"}
    end

    test "applies the overrides in order", %{tmp_dir: dir} do
      overrides = [
        {["components", "schemas", "Thing"], {:replace, %{"example" => 1}}},
        {["components", "schemas", "Thing", "example"], {:replace, 2}}
      ]

      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert thing(Codegen.load_spec(target)) == %{"example" => 2}
    end

    test "raises naming the path of an override the spec does not have", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Thing", "gone"], :delete}]
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert_raise ArgumentError,
                   ~r/override.*\["components", "schemas", "Thing", "gone"\]/s,
                   fn -> Codegen.load_spec(target) end
    end

    test "raises when the path runs through a value that is not a map", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Thing", "example", "deeper"], :delete}]
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert_raise ArgumentError, ~r/"example", "deeper"/, fn -> Codegen.load_spec(target) end
    end

    test ":merge adds keys to the map at the path and keeps the existing ones", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Thing"], {:merge, %{"added" => 1, "more" => 2}}}]
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert thing(Codegen.load_spec(target)) ==
               Map.merge(@schemas["Thing"], %{"added" => 1, "more" => 2})
    end

    test ":merge raises naming the path and the key when the key exists", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Thing"], {:merge, %{"added" => 1, "type" => "x"}}}]
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert_raise ArgumentError,
                   ~r/override.*\["components", "schemas", "Thing"\].*already has the key "type"/s,
                   fn -> Codegen.load_spec(target) end
    end

    test ":merge raises for a path the spec does not have", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Gone"], {:merge, %{"added" => 1}}}]
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert_raise ArgumentError,
                   ~r/override.*\["components", "schemas", "Gone"\].*no such path/s,
                   fn -> Codegen.load_spec(target) end
    end

    test ":merge raises when the value at the path is not a map", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Thing", "example"], {:merge, %{"added" => 1}}}]
      target = dir |> target(paths(), %{}, @schemas) |> with_overrides(dir, overrides)

      assert_raise ArgumentError,
                   ~r/override.*\["components", "schemas", "Thing", "example"\].*not a map/s,
                   fn -> Codegen.load_spec(target) end
    end

    test "generate/1 renders the overridden spec", %{tmp_dir: dir} do
      overrides = [{["components", "schemas", "Thing", "description"], {:replace, "Overridden"}}]
      operations = %{{"get", "/a/{day}"} => [name: :a, args: ["day"]]}
      target = dir |> target(paths(), operations, @schemas) |> with_overrides(dir, overrides)

      assert {_path, source} =
               target |> Codegen.generate() |> List.keyfind("lib/x/schemas/thing.ex", 0)

      assert source =~ "Overridden"
      refute source =~ "Original"
    end
  end

  describe "targets/0 and the personal spec" do
    setup do
      target = Codegen.targets()["personal"]
      prefix = Module.concat(__MODULE__, "Personal#{System.unique_integer([:positive])}")
      {operations, _} = Code.eval_file(target.operations)
      {:ok, target: %{target | prefix: prefix}, operations: operations, prefix: prefix}
    end

    test "has the personal target" do
      assert %{
               source_url:
                 "https://developer.garmin.com/gc-developer-program/personal/swagger-docs/",
               spec: "priv/specs/personal/openapi.json",
               operations: "priv/specs/personal/operations.exs",
               overrides: "priv/specs/personal/overrides.exs",
               prefix: Nimrag.Personal,
               title: "Garmin Personal API",
               module_path: "lib/nimrag/personal.ex",
               schemas_dir: "lib/nimrag/personal/schemas"
             } = Codegen.targets()["personal"]
    end

    test "the personal overrides fix the schemas the spec gets wrong", %{target: target} do
      raw = target.spec |> File.read!() |> Jason.decode!()
      schemas = Codegen.load_spec(target)["components"]["schemas"]

      assert raw["components"]["schemas"]["ConnectDate"]["type"] == "object"
      assert raw["components"]["schemas"]["ConnectTimestamp"]["type"] == "object"

      assert %{"type" => "string", "format" => "date", "description" => "Calendar date" <> _} =
               schemas["ConnectDate"]

      assert %{"type" => "string", "description" => "Timestamp as a zoneless" <> _} =
               schemas["ConnectTimestamp"]

      refute Map.has_key?(schemas["ConnectTimestamp"], "format")

      assert raw["components"]["schemas"]["LocalTime"]["type"] == "object"
      assert %{"type" => "string", "format" => "time", "example" => "18:59"} = schemas["LocalTime"]

      assert schemas["LocalTime"]["description"] ==
               raw["components"]["schemas"]["LocalTime"]["description"]

      assert schemas["MovementV2DTO"]["type"] == "object"
      refute Map.has_key?(schemas["MovementV2DTO"], "example")

      values = ["MultiValueWellnessChartItemDTO", "properties", "values", "additionalProperties"]
      assert get_in(raw["components"]["schemas"], values) == %{"type" => "number"}
      assert get_in(schemas, values) == %{"type" => "number", "nullable" => true}

      rows = [
        {"DailyHeartRateDTO", "heartRateValues"},
        {"DailyHeartRateDTO", "abnormalHRValuesArray"},
        {"DailySpO2AndAcclimationDTO", "spO2HourlyAverages"},
        {"DailySpO2AndAcclimationDTO", "monitoringEnvironmentValues"},
        {"DailySpO2AndAcclimationDTO", "spO2SingleValues"},
        {"BodyBatteryDailyReportDTO", "bodyBatteryValuesArray"}
      ]

      for {schema, property} <- rows do
        path = [schema, "properties", property, "items", "items"]
        assert get_in(raw["components"]["schemas"], path) == %{"type" => "object"}
        assert get_in(schemas, path) == %{"type" => "number", "nullable" => true}

        description = [schema, "properties", property, "description"]
        assert get_in(schemas, description) == get_in(raw["components"]["schemas"], description)
      end
    end

    test "the personal overrides fix the types the spec contradicts", %{target: target} do
      raw = target.spec |> File.read!() |> Jason.decode!()
      loaded = Codegen.load_spec(target)
      response = ["responses", "200", "content", "application/json", "schema"]
      fitness_age = ["paths", "/fitnessage-service/fitnessage/v2/{calendarDate}", "get" | response]

      assert %{"type" => "array", "items" => %{"$ref" => "#/components/schemas/FitnessAgeDTO"}} =
               get_in(raw, fitness_age)

      assert get_in(loaded, fitness_age) == %{"$ref" => "#/components/schemas/FitnessAgeDTO"}

      goal = ["components", "schemas", "UserGoalDTO", "properties"]

      assert get_in(raw, goal ++ ["updateDate", "allOf"]) == [
               %{"$ref" => "#/components/schemas/ConnectDate"}
             ]

      assert get_in(loaded, goal ++ ["updateDate", "allOf"]) ==
               get_in(loaded, goal ++ ["createDate", "allOf"])

      assert get_in(loaded, goal ++ ["updateDate", "description"]) ==
               get_in(raw, goal ++ ["updateDate", "description"])

      calendar_date = ["components", "schemas", "DailySleepDTO", "properties", "calendarDate"]
      refute Map.has_key?(get_in(raw, calendar_date), "format")
      assert get_in(loaded, calendar_date) == Map.put(get_in(raw, calendar_date), "format", "date")
    end

    test "the personal overrides add the keys Garmin sends and the spec lacks", %{target: target} do
      raw = target.spec |> File.read!() |> Jason.decode!()
      loaded = Codegen.load_spec(target)

      merged = %{
        "DailySleepDTO" => %{"retro" => "boolean"},
        "UserInfoDto" => %{"userPro" => "boolean"},
        "HydrationV2DTO" => %{"consumedInMl" => "integer"},
        "BodyBatteryActivityEventDTO" => %{
          "activityId" => "integer",
          "activityName" => "string",
          "activityType" => "string",
          "deviceId" => "integer",
          "eventUpdateTimeGmt" => "string"
        },
        "VO2MaxDTO" => %{"sport" => "string", "subSport" => "string"},
        "DateWeightDTO" => %{"samplePk" => "integer", "sourceType" => "string"}
      }

      for {schema, keys} <- merged, {key, type} <- keys do
        properties = ["components", "schemas", schema, "properties"]
        refute Map.has_key?(get_in(raw, properties), key)

        assert %{"type" => ^type, "description" => "Not in Garmin's spec" <> _} =
                 get_in(loaded, properties ++ [key])

        assert Map.keys(get_in(raw, properties)) -- Map.keys(get_in(loaded, properties)) == []
      end

      event = [
        "components",
        "schemas",
        "BodyBatteryActivityEventDTO",
        "properties",
        "eventUpdateTimeGmt"
      ]

      assert %{"format" => "date-time"} = get_in(loaded, event)
    end

    test "generates every schema and the module, deterministically", %{target: target} do
      files = Codegen.generate(target)
      schemas = target |> Codegen.load_spec() |> Schema.names()

      assert length(files) == length(schemas) + 1
      assert files == Codegen.generate(target)
      assert files == Enum.sort_by(files, &elem(&1, 0))
      assert "lib/nimrag/personal.ex" in Enum.map(files, &elem(&1, 0))
    end

    test "compiles together and exports every function", ctx do
      %{target: target, operations: operations, prefix: prefix} = ctx

      paths =
        for {path, source} <- Codegen.generate(target) do
          file = Path.join(ctx.tmp_dir, path)
          File.mkdir_p!(Path.dirname(file))
          File.write!(file, source)
          file
        end

      assert {:ok, _modules, %{compile_warnings: [], runtime_warnings: []}} =
               Kernel.ParallelCompiler.compile(paths, return_diagnostics: true)

      exported = :functions |> prefix.__info__() |> Keyword.keys() |> Enum.uniq() |> Enum.sort()
      names = operations |> Map.values() |> Enum.map(& &1[:name])
      expected = Enum.sort(names ++ Enum.map(names, &:"#{&1}_req"))

      assert exported == expected
    end
  end
end

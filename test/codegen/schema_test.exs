defmodule Nimrag.Codegen.SchemaTest do
  use ExUnit.Case, async: true

  alias Nimrag.Codegen.Schema

  @spec_map %{
    "components" => %{
      "schemas" => %{
        "Child" => %{
          "type" => "object",
          "properties" => %{"name" => %{"type" => "string"}}
        },
        "Everything" => %{
          "type" => "object",
          "description" => "Every kind of field.",
          "properties" => %{
            "aString" => %{"type" => "string", "description" => "Plain text."},
            "aDate" => %{"type" => "string", "format" => "date"},
            "aDateTime" => %{"type" => "string", "format" => "date-time"},
            "startTimeLocal" => %{"type" => "string", "format" => "date-time"},
            "localizedAt" => %{"type" => "string", "format" => "date-time"},
            "startTimelocal" => %{"type" => "string", "format" => "date-time"},
            "aLocalThing" => %{"type" => "string", "format" => "date-time"},
            "aTime" => %{"type" => "string", "format" => "time"},
            "aUuid" => %{"type" => "string", "format" => "uuid"},
            "anEnum" => %{
              "type" => "string",
              "description" => "Kind of thing.\nSecond line.",
              "enum" => ["ALPHA", "BETA"]
            },
            "anInt" => %{"type" => "integer", "format" => "int32"},
            "aNumber" => %{"type" => "number", "format" => "double"},
            "aBool" => %{"type" => "boolean"},
            "aRef" => %{"$ref" => "#/components/schemas/Child"},
            "aClock" => %{"$ref" => "#/components/schemas/Clock"},
            "anAllOf" => %{
              "description" => "Wrapped ref.",
              "allOf" => [%{"$ref" => "#/components/schemas/Child"}]
            },
            "aList" => %{"type" => "array", "items" => %{"$ref" => "#/components/schemas/Child"}},
            "aMap" => %{"type" => "object", "additionalProperties" => %{"type" => "integer"}},
            "anOpenMap" => %{"type" => "object", "additionalProperties" => true},
            "aNullableList" => %{
              "type" => "array",
              "items" => %{"type" => "number", "nullable" => true}
            },
            "aNullableMap" => %{
              "type" => "object",
              "additionalProperties" => %{"type" => "number", "nullable" => true}
            },
            "aNullableField" => %{"type" => "integer", "nullable" => true},
            "anObject" => %{"type" => "object"},
            "anUnknown" => %{"type" => "wat"},
            "maxHR" => %{"type" => "integer"}
          }
        },
        "Clock" => %{
          "type" => "string",
          "format" => "time",
          "description" => "Time of day, hh:mm.",
          "example" => "18:59"
        },
        "Count" => %{"type" => "integer"},
        "Bare" => %{"type" => "object"},
        "Quoted" => %{
          "type" => "object",
          "description" => ~s(Has """ and \#{interpolation} in it.),
          "properties" => %{"x" => %{"type" => "integer", "description" => ~s(Also """.)}}
        }
      }
    }
  }

  @title "Garmin Personal API"

  defp render(spec, name, prefix), do: Schema.render(spec, name, prefix, @title)

  defp unique_prefix, do: Module.concat(__MODULE__, "P#{System.unique_integer([:positive])}")

  # Renders and compiles the given schemas, returns the prefix.
  defp compile!(spec, names) do
    prefix = unique_prefix()

    for name <- names do
      Code.compile_string(render(spec, name, prefix))
    end

    prefix
  end

  defp decode(prefix, name, map) do
    Schema.module_name(prefix, name).from_api_response(map)
  end

  setup do
    {:ok, prefix: compile!(@spec_map, ["Child", "Clock", "Count", "Everything", "Bare", "Quoted"])}
  end

  describe "module_name/2" do
    test "puts the schema under <prefix>.Schemas" do
      assert Schema.module_name(Nimrag.Personal, "DailySleepDTO") ==
               Nimrag.Personal.Schemas.DailySleepDTO
    end
  end

  describe "render/4 decoding" do
    test "decodes every scalar format", %{prefix: prefix} do
      assert {:ok, e} =
               decode(prefix, "Everything", %{
                 "aString" => "hi",
                 "aDate" => "2024-04-01",
                 "aDateTime" => "2024-04-01T12:00:00+02:00",
                 "aTime" => "06:30",
                 "aUuid" => "4a8b5b4e-5c1a-4b43-9a53-0d6a2c3f2f11",
                 "anEnum" => "ALPHA",
                 "anInt" => 7,
                 "aNumber" => 1.5,
                 "aBool" => true,
                 "maxHR" => 181
               })

      assert e.a_string == "hi"
      assert e.a_date == ~D[2024-04-01]
      assert e.a_date_time == ~U[2024-04-01 10:00:00Z]
      assert e.a_time == ~T[06:30:00]
      assert e.a_uuid == "4a8b5b4e-5c1a-4b43-9a53-0d6a2c3f2f11"
      assert e.an_enum == "ALPHA"
      assert e.an_int == 7
      assert e.a_number == 1.5
      assert e.a_bool == true
      assert e.max_hr == 181
    end

    test "decodes a date-time key ending in Local to the wall-clock NaiveDateTime", ctx do
      assert {:ok, e} =
               decode(ctx.prefix, "Everything", %{
                 "aDateTime" => "2024-04-01T23:10:00.0",
                 "startTimeLocal" => "2024-04-01T23:10:00.0",
                 "localizedAt" => "2024-04-01T23:10:00.0",
                 "startTimelocal" => "2024-04-01T23:10:00.0",
                 "aLocalThing" => 1_711_926_600_000
               })

      assert e.a_date_time == ~U[2024-04-01 23:10:00.0Z]
      assert e.start_time_local == ~N[2024-04-01 23:10:00.0]
      assert %DateTime{} = e.localized_at
      assert %DateTime{} = e.start_timelocal
      assert %DateTime{} = e.a_local_thing

      assert {:ok, e} = decode(ctx.prefix, "Everything", %{"startTimeLocal" => 1_712_010_600_000})
      assert e.start_time_local == ~N[2024-04-01 22:30:00.000]
    end

    test "renders NaiveDateTime only for a date-time key ending in Local" do
      source = render(@spec_map, "Everything", Nimrag.Personal)

      assert source =~ "start_time_local: nil | NaiveDateTime.t()"
      assert source =~ "nullable(naive_datetime())"
      assert source =~ "localized_at: nil | DateTime.t()"
      assert source =~ "start_timelocal: nil | DateTime.t()"
      assert source =~ "a_local_thing: nil | DateTime.t()"
      assert source =~ "a_date_time: nil | DateTime.t()"
    end

    test "decodes a nested ref, an allOf ref and a list of refs", %{prefix: prefix} do
      child = Schema.module_name(prefix, "Child")

      assert {:ok, e} =
               decode(prefix, "Everything", %{
                 "aRef" => %{"name" => "one"},
                 "anAllOf" => %{"name" => "two"},
                 "aList" => [%{"name" => "three"}, %{"name" => "four"}]
               })

      assert e.a_ref == struct!(child, name: "one")
      assert e.an_all_of == struct!(child, name: "two")
      assert e.a_list == [struct!(child, name: "three"), struct!(child, name: "four")]
    end

    test "decodes additionalProperties maps", %{prefix: prefix} do
      assert {:ok, e} =
               decode(prefix, "Everything", %{
                 "aMap" => %{"a" => 1, "b" => 2},
                 "anOpenMap" => %{"x" => "anything", "y" => [1]}
               })

      assert e.a_map == %{"a" => 1, "b" => 2}
      assert e.an_open_map == %{"x" => "anything", "y" => [1]}
    end

    test "decodes null items of a nullable list and null values of a nullable map", ctx do
      assert {:ok, e} =
               decode(ctx.prefix, "Everything", %{
                 "aNullableList" => [1, nil, 2.5],
                 "aNullableMap" => %{"a" => nil, "b" => 3}
               })

      assert e.a_nullable_list == [1, nil, 2.5]
      assert e.a_nullable_map == %{"a" => nil, "b" => 3}
    end

    test "still rejects null items and values where the spec does not say nullable", ctx do
      assert {:error, _} = decode(ctx.prefix, "Everything", %{"aList" => [nil]})
      assert {:error, _} = decode(ctx.prefix, "Everything", %{"aMap" => %{"a" => nil}})
    end

    test "still rejects a non-number item of a nullable list", %{prefix: prefix} do
      assert {:error, _} = decode(prefix, "Everything", %{"aNullableList" => ["x"]})
    end

    test "passes through objects without properties and unknown types", %{prefix: prefix} do
      assert {:ok, e} =
               decode(prefix, "Everything", %{"anObject" => %{"k" => 1}, "anUnknown" => 3})

      assert e.an_object == %{"k" => 1}
      assert e.an_unknown == 3
    end

    test "decodes a missing key to nil", %{prefix: prefix} do
      assert {:ok, e} = decode(prefix, "Everything", %{})
      assert e.an_int == nil
      assert e.a_ref == nil
      assert e.a_date_time == nil
    end

    test "decodes an explicit null to nil for every kind of field", %{prefix: prefix} do
      nulls =
        Map.new(@spec_map["components"]["schemas"]["Everything"]["properties"], fn {k, _} ->
          {k, nil}
        end)

      assert {:ok, e} = decode(prefix, "Everything", nulls)

      assert e |> Map.from_struct() |> Map.values() |> Enum.all?(&is_nil/1)
    end

    test "ignores unknown keys", %{prefix: prefix} do
      assert {:ok, e} = decode(prefix, "Everything", %{"anInt" => 1, "garminAddedThis" => "x"})
      assert e.an_int == 1
      refute Map.has_key?(e, :garmin_added_this)
    end

    test "accepts an integer where the spec says number", %{prefix: prefix} do
      assert {:ok, %{a_number: 3}} = decode(prefix, "Everything", %{"aNumber" => 3})
    end

    test "rejects a string where the spec says integer", %{prefix: prefix} do
      assert {:error, {:invalid_response, _, _}} = decode(prefix, "Everything", %{"anInt" => "7"})
    end

    test "rejects a bad nested value", %{prefix: prefix} do
      assert {:error, _} = decode(prefix, "Everything", %{"aList" => [%{"name" => 1}]})
    end

    test "a scalar schema decodes the scalar, wherever it is referenced", %{prefix: prefix} do
      assert {:ok, e} = decode(prefix, "Everything", %{"aClock" => "06:30"})
      assert e.a_clock == ~T[06:30:00]

      assert decode(prefix, "Clock", "18:59") == {:ok, ~T[18:59:00]}
      assert decode(prefix, "Count", 3) == {:ok, 3}
      assert {:error, {:invalid_response, _, "x"}} = decode(prefix, "Count", "x")
      assert {:error, _} = decode(prefix, "Everything", %{"aClock" => "no time"})
    end

    test "a scalar schema is a module without a struct", %{prefix: prefix} do
      clock = Schema.module_name(prefix, "Clock")

      refute function_exported?(clock, :__struct__, 0)

      source = render(@spec_map, "Clock", prefix)
      assert source =~ "Time of day, hh:mm."
      assert source =~ "@type t() :: Time.t()"
    end

    test "renders a schema without properties as an empty struct", %{prefix: prefix} do
      assert {:ok, bare} = decode(prefix, "Bare", %{"whatever" => 1})
      assert Map.from_struct(bare) == %{}
    end

    test "raises for a top-level schema that is neither an object nor a scalar" do
      for schema <- [%{"type" => "array", "items" => %{"type" => "string"}}, %{}] do
        spec = put_in(@spec_map, ["components", "schemas", "Listy"], schema)

        assert_raise ArgumentError, ~r/Listy.*object or a scalar/, fn ->
          render(spec, "Listy", Nimrag.Personal)
        end
      end
    end
  end

  describe "render/4 source" do
    test "starts with the generated header" do
      source = render(@spec_map, "Child", Nimrag.Personal)
      assert String.starts_with?(source, "# Generated by mix nimrag.gen. Do not edit.\n")
    end

    test "names nothing of Personal when the prefix and title are another" do
      for name <- ["Child", "Count"] do
        source = Schema.render(@spec_map, name, Foo.Bar, "Garmin Foo API")

        assert source =~ "defmodule Foo.Bar.Schemas.#{name} do"
        assert source =~ "Garmin Foo API"
        refute source =~ "Personal"
      end
    end

    test "hides schematic/0 from the docs and specs it" do
      for name <- ["Child", "Count"] do
        source = render(@spec_map, name, Nimrag.Personal)

        assert source =~
                 ~r/  @doc false\n  @spec schematic\(\) :: Schematic\.t\(\)\n  def schematic/
      end
    end

    test "is unchanged by the project formatter" do
      for name <- Map.keys(@spec_map["components"]["schemas"]) do
        source = render(@spec_map, name, Nimrag.Personal)
        assert source == Nimrag.Codegen.Source.format(source)
      end
    end

    test "is deterministic and sorted by spec key" do
      source = render(@spec_map, "Everything", Nimrag.Personal)
      assert source == render(@spec_map, "Everything", Nimrag.Personal)

      # more than 32 keys, so the map does not iterate in key order by itself
      keys = Enum.map(0..39, &"k#{&1 |> Integer.to_string() |> String.pad_leading(2, "0")}")
      props = Map.new(keys, &{&1, %{"type" => "integer"}})
      spec = put_in(@spec_map, ["components", "schemas", "Child", "properties"], props)
      source = render(spec, "Child", Nimrag.Personal)

      assert Enum.map(Regex.scan(~r/optional\(\{"(k\d+)"/, source), &List.last/1) == keys
      assert Enum.map(Regex.scan(~r/\n\s+(k\d+): nil \| integer/, source), &List.last/1) == keys
    end

    test "uses the schema description as moduledoc" do
      source = render(@spec_map, "Everything", Nimrag.Personal)
      assert doc_attribute(source, :moduledoc) == "Every kind of field."
    end

    test "falls back to a default moduledoc, for a scalar too, and for a blank description" do
      blank = put_in(@spec_map, ["components", "schemas", "Child", "description"], "  \n ")

      for {spec, name} <- [{@spec_map, "Child"}, {blank, "Child"}, {@spec_map, "Count"}] do
        source = render(spec, name, Nimrag.Personal)
        assert doc_attribute(source, :moduledoc) == "#{name} from the Garmin Personal API."
      end
    end

    test "documents each field in the typedoc, with enum values" do
      source = render(@spec_map, "Everything", Nimrag.Personal)
      typedoc = doc_attribute(source, :typedoc)

      assert typedoc =~ "* `a_string` - Plain text.\n"
      assert typedoc =~ "* `a_date`\n"

      assert typedoc =~
               "* `an_enum` - Kind of thing.\n  Second line. Allowed values: `ALPHA`, `BETA`.\n"

      assert typedoc =~ "* `an_all_of` - Wrapped ref.\n"
    end

    test "keeps descriptions containing heredoc delimiters and interpolation intact", %{
      prefix: prefix
    } do
      assert {:ok, _} = decode(prefix, "Quoted", %{"x" => 1})
      source = render(@spec_map, "Quoted", Nimrag.Personal)
      assert doc_attribute(source, :moduledoc) == ~s(Has """ and \#{interpolation} in it.)
      assert doc_attribute(source, :typedoc) == ~s(* `x` - Also """.)
    end

    # inspect/1 truncates lists at 50 entries on Elixir 1.16 and, as measured on 1.20,
    # somewhere between 200 and 224, so use a size that truncates on both.
    test "renders and compiles a schema with 300 properties" do
      keys = Enum.map(0..299, &"k#{&1 |> Integer.to_string() |> String.pad_leading(3, "0")}")
      props = Map.new(keys, &{&1, %{"type" => "integer"}})
      spec = put_in(@spec_map, ["components", "schemas", "Child", "properties"], props)
      prefix = compile!(spec, ["Child"])

      assert {:ok, child} = decode(prefix, "Child", Map.new(keys, &{&1, 1}))
      assert child |> Map.from_struct() |> map_size() == 300
      assert child.k299 == 1
    end

    test "keeps a long description that needs a quoted string literal intact" do
      long = ~s(""") <> String.duplicate("x", 5_000)

      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "description"], long)

      assert doc_attribute(render(spec, "Child", Nimrag.Personal), :moduledoc) == long
    end

    test "raises when a referenced schema's name would shadow a module the output uses" do
      for name <- ["Date", "DateTime", "NaiveDateTime", "Time", "String", "Schematic"] do
        spec = spec_with_ref(name)

        assert_raise ArgumentError, ~r/#{name}/, fn ->
          render(spec, "Child", Nimrag.Personal)
        end
      end
    end

    test "raises for a schema name that is not a valid module name" do
      for bad <- ["foo", "1Foo", "foo-bar", "Foo.Bar", "Foo\n"] do
        spec =
          @spec_map
          |> put_in(["components", "schemas", bad], %{"type" => "object"})
          |> put_in(["components", "schemas", "Child", "properties", "x"], %{
            "$ref" => "#/components/schemas/#{bad}"
          })

        shown = bad |> inspect() |> String.trim("\"") |> Regex.escape()

        assert_raise ArgumentError, ~r/#{shown}/, fn ->
          render(spec, bad, Nimrag.Personal)
        end

        assert_raise ArgumentError, ~r/#{shown}/, fn ->
          render(spec, "Child", Nimrag.Personal)
        end
      end
    end

    test "documents non-string enum values and untyped arrays" do
      spec =
        put_in(@spec_map, ["components", "schemas", "Child"], %{
          "type" => "object",
          "properties" => %{
            "n" => %{"type" => "integer", "enum" => [1, 2]},
            "l" => %{"type" => "array"}
          }
        })

      source = render(spec, "Child", Nimrag.Personal)
      assert doc_attribute(source, :typedoc) =~ "* `n` - Allowed values: `1`, `2`."
      assert source =~ "nullable(list(any()))"
    end

    test "renders nullable once for a nullable field, and inside a list and a map" do
      source = render(@spec_map, "Everything", Nimrag.Personal)

      assert source =~ "optional({\"aNullableField\", :a_nullable_field}) => nullable(int())"
      assert source =~ "a_nullable_field: nil | integer()"
      assert source =~ "=> nullable(list(nullable(number())))"
      assert source =~ "a_nullable_list: nil | [nil | number()]"
      assert source =~ "nullable(map(keys: str(), values: nullable(number())))"
      assert source =~ "a_nullable_map: nil | %{optional(String.t()) => nil | number()}"
      refute source =~ "nullable(nullable("
      refute source =~ "nil | nil"
    end

    test "keeps the alias of a schema referenced by a nullable list item or map value" do
      ref = %{"allOf" => [%{"$ref" => "#/components/schemas/Bare"}], "nullable" => true}

      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "properties"], %{
          "l" => %{"type" => "array", "items" => ref},
          "m" => %{"type" => "object", "additionalProperties" => ref}
        })

      source = render(spec, "Child", Nimrag.Personal)
      assert source =~ "alias Nimrag.Personal.Schemas.Bare"
      assert source =~ "list(nullable(Bare.schematic()))"
      assert source =~ "values: nullable(Bare.schematic())"

      prefix = compile!(spec, ["Bare", "Child"])
      bare = Schema.module_name(prefix, "Bare")

      assert {:ok, child} = decode(prefix, "Child", %{"l" => [%{}, nil], "m" => %{"a" => nil}})
      assert child.l == [struct!(bare), nil]
      assert child.m == %{"a" => nil}
    end

    test "sorts and deduplicates the aliases of referenced schemas" do
      ref = &%{"$ref" => "#/components/schemas/#{&1}"}

      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "properties"], %{
          "a" => ref.("Quoted"),
          "b" => ref.("Bare"),
          "c" => ref.("Quoted")
        })

      source = render(spec, "Child", Nimrag.Personal)
      aliases = Regex.scan(~r/alias (\S+)/, source)

      assert Enum.map(aliases, &List.last/1) ==
               ["Nimrag.Personal.Schemas.Bare", "Nimrag.Personal.Schemas.Quoted"]
    end

    test "raises for an unknown schema name" do
      assert_raise ArgumentError, ~r/Nope/, fn ->
        render(@spec_map, "Nope", Nimrag.Personal)
      end
    end

    test "raises for a $ref that is not a known component schema" do
      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "properties", "x"], %{
          "$ref" => "#/components/schemas/Missing"
        })

      assert_raise ArgumentError, ~r/Missing/, fn ->
        render(spec, "Child", Nimrag.Personal)
      end

      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "properties", "x"], %{
          "$ref" => "other.json#/Foo"
        })

      assert_raise ArgumentError, ~r/other.json/, fn ->
        render(spec, "Child", Nimrag.Personal)
      end
    end

    test "raises when two keys share a snake_case name" do
      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "properties"], %{
          "fooBar" => %{"type" => "integer"},
          "foo_bar" => %{"type" => "integer"}
        })

      assert_raise ArgumentError, ~r/foo_bar/, fn ->
        render(spec, "Child", Nimrag.Personal)
      end
    end

    test "raises when a key has no valid snake_case name" do
      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "properties"], %{
          "not-valid" => %{"type" => "integer"}
        })

      assert_raise ArgumentError, ~r/not-valid/, fn ->
        render(spec, "Child", Nimrag.Personal)
      end
    end

    test "raises when a key is a name followed by a newline" do
      spec =
        put_in(@spec_map, ["components", "schemas", "Child", "properties"], %{
          "id\n" => %{"type" => "integer"}
        })

      assert_raise ArgumentError, ~r/cannot derive a field name/, fn ->
        render(spec, "Child", Nimrag.Personal)
      end
    end

    test "raises when the properties are not an object" do
      for properties <- [nil, ["a"], "a"] do
        spec = put_in(@spec_map, ["components", "schemas", "Child", "properties"], properties)

        assert_raise ArgumentError, ~r/Child.*properties/, fn ->
          render(spec, "Child", Nimrag.Personal)
        end
      end
    end
  end

  describe "render/4 cycles" do
    defp object(properties), do: %{"type" => "object", "properties" => properties}
    defp ref(name), do: %{"$ref" => "#/components/schemas/#{name}"}

    defp spec_of(schemas), do: %{"components" => %{"schemas" => schemas}}

    test "raises for a schema that refers to itself, naming the cycle" do
      spec = spec_of(%{"A" => object(%{"a" => ref("A")})})

      assert_raise ArgumentError, ~r/A -> A/, fn -> render(spec, "A", Nimrag.Personal) end
    end

    test "raises for a cycle through other schemas, a list and an allOf" do
      spec =
        spec_of(%{
          "A" => object(%{"b" => %{"type" => "array", "items" => ref("B")}}),
          "B" => object(%{"c" => %{"allOf" => [ref("C")]}}),
          "C" => object(%{"a" => %{"type" => "object", "additionalProperties" => ref("A")}})
        })

      for name <- ["A", "B", "C"] do
        assert_raise ArgumentError, ~r/cycle.*#{name} -> .* -> .* -> #{name}/, fn ->
          render(spec, name, Nimrag.Personal)
        end
      end
    end

    test "names a cycle that does not pass through the schema's first ref" do
      spec =
        spec_of(%{
          "A" => object(%{"leaf" => ref("Leaf"), "b" => ref("B")}),
          "B" => object(%{"a" => ref("A")}),
          "Leaf" => object(%{"n" => %{"type" => "integer"}})
        })

      assert_raise ArgumentError, ~r/A -> B -> A/, fn -> render(spec, "A", Nimrag.Personal) end
    end

    test "renders a schema that only leads into a cycle, and raises for the cycle's members" do
      spec =
        spec_of(%{
          "D" => object(%{"a" => ref("A")}),
          "A" => object(%{"b" => ref("B")}),
          "B" => object(%{"a" => ref("A")})
        })

      assert render(spec, "D", Nimrag.Personal) =~ "defmodule Nimrag.Personal.Schemas.D"

      for name <- ["A", "B"] do
        assert_raise ArgumentError, ~r/cycle/, fn -> render(spec, name, Nimrag.Personal) end
      end
    end

    test "renders a diamond of refs, which is not a cycle" do
      spec =
        spec_of(%{
          "Top" => object(%{"l" => ref("Left"), "r" => ref("Right")}),
          "Left" => object(%{"s" => ref("Shared")}),
          "Right" => object(%{"s" => ref("Shared")}),
          "Shared" => object(%{"n" => %{"type" => "integer"}})
        })

      assert render(spec, "Top", Nimrag.Personal) =~ "defmodule Nimrag.Personal.Schemas.Top"
    end

    # Each level has two schemas and each refers to both schemas of the next level: 2^25 paths
    # from the top, but only 50 schemas.
    @tag timeout: 10_000
    test "renders a deep diamond of shared refs in under a second" do
      levels = 25

      schemas =
        for n <- 0..levels, side <- ["A", "B"], into: %{} do
          properties =
            if n == levels,
              do: %{"n" => %{"type" => "integer"}},
              else: %{"a" => ref("A#{n + 1}"), "b" => ref("B#{n + 1}")}

          {side <> Integer.to_string(n), object(properties)}
        end

      spec = spec_of(schemas)

      {microseconds, source} = :timer.tc(fn -> render(spec, "A0", Nimrag.Personal) end)

      assert source =~ "defmodule Nimrag.Personal.Schemas.A0"
      assert microseconds < 1_000_000
    end
  end

  defp spec_with_ref(name) do
    @spec_map
    |> put_in(["components", "schemas", name], %{"type" => "object"})
    |> put_in(["components", "schemas", "Child", "properties", "x"], %{
      "$ref" => "#/components/schemas/#{name}"
    })
  end

  # Compiled modules keep no beam file to read docs from, so evaluate the attribute value.
  defp doc_attribute(source, attribute) do
    {:defmodule, _, [_, [do: {:__block__, _, body}]]} = Code.string_to_quoted!(source)
    {:@, _, [{^attribute, _, [doc]}]} = Enum.find(body, &match?({:@, _, [{^attribute, _, _}]}, &1))

    {text, _} = Code.eval_quoted(doc)
    String.trim_trailing(text)
  end
end

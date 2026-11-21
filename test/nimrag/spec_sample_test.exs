defmodule Nimrag.SpecSampleTest do
  use ExUnit.Case, async: true

  alias Nimrag.SpecSample

  @prefix "#/components/schemas/"
  defp ref(name), do: %{"$ref" => @prefix <> name}

  defp body(schema, schemas \\ %{}),
    do: SpecSample.body(%{"components" => %{"schemas" => schemas}}, schema)

  describe "scalars" do
    test "use the example when there is one" do
      assert body(%{"type" => "integer", "example" => 42}) == 42

      assert body(%{"type" => "string", "format" => "date", "example" => "1989-10-01"}) ==
               "1989-10-01"
    end

    test "string formats" do
      assert body(%{"type" => "string", "format" => "date"}) == "2026-01-02"
      assert body(%{"type" => "string", "format" => "date-time"}) == "2026-01-02T03:04:05.0"
      assert body(%{"type" => "string", "format" => "time"}) == "12:34"
      assert body(%{"type" => "string", "format" => "uuid"}) =~ ~r/^[0-9a-f-]{36}$/
      assert body(%{"type" => "string"}) == "string"
    end

    test "an enum takes its first value" do
      assert body(%{"type" => "string", "enum" => ["A", "B"]}) == "A"
      assert body(%{"enum" => ["only"]}) == "only"
    end

    test "numbers and booleans" do
      assert body(%{"type" => "integer"}) == 1
      assert body(%{"type" => "number"}) == 1.5
      assert body(%{"type" => "boolean"}) == true
    end

    test "an untyped schema is nil" do
      assert body(%{}) == nil
    end
  end

  describe "composites" do
    test "an array holds one element" do
      assert body(%{"type" => "array", "items" => %{"type" => "integer"}}) == [1]
    end

    test "additionalProperties holds one key" do
      assert body(%{
               "type" => "object",
               "additionalProperties" => %{"type" => "boolean"}
             }) == %{"key" => true}
    end

    test "an object holds every property" do
      schema = %{
        "type" => "object",
        "properties" => %{"a" => %{"type" => "integer"}, "b" => %{"type" => "string"}}
      }

      assert body(schema) == %{"a" => 1, "b" => "string"}
    end

    test "a $ref and a single allOf ref resolve to the schema" do
      schemas = %{"T" => %{"type" => "integer"}}

      assert body(ref("T"), schemas) == 1
      assert body(%{"allOf" => [ref("T")]}, schemas) == 1
    end

    test "a schema's example wins over its properties" do
      schemas = %{
        "T" => %{
          "type" => "object",
          "example" => %{"a" => 9},
          "properties" => %{"a" => %{"type" => "integer"}}
        }
      }

      assert body(ref("T"), schemas) == %{"a" => 9}
    end

    test "a node's own example wins over its $ref and allOf" do
      schemas = %{"T" => %{"type" => "integer"}}

      assert body(%{"$ref" => @prefix <> "T", "example" => 7}, schemas) == 7
      assert body(%{"allOf" => [ref("T")], "example" => 8}, schemas) == 8
    end

    test "raises for a $ref to a schema the spec does not have" do
      for schema <- [
            ref("Missing"),
            %{"allOf" => [ref("Missing")]},
            %{"type" => "array", "items" => ref("Missing")}
          ] do
        assert_raise ArgumentError, ~r/Missing/, fn -> body(schema) end
      end
    end

    test "a recursive ref ends in nil" do
      schemas = %{
        "Node" => %{
          "type" => "object",
          "properties" => %{"next" => ref("Node"), "n" => %{"type" => "integer"}}
        }
      }

      assert body(ref("Node"), schemas) == %{"next" => nil, "n" => 1}
    end

    test "a ref seen twice in different branches is not a cycle" do
      schemas = %{"T" => %{"type" => "integer"}}

      schema = %{
        "type" => "object",
        "properties" => %{"a" => ref("T"), "b" => ref("T")}
      }

      assert body(schema, schemas) == %{"a" => 1, "b" => 1}
    end
  end
end

defmodule Nimrag.Codegen.SourceTest do
  use ExUnit.Case, async: true

  alias Nimrag.Codegen.Source

  describe "identifier?/1" do
    test "accepts lowercase names with digits and underscores" do
      for name <- ["a", "as_of", "a_", "a1"], do: assert(Source.identifier?(name))
    end

    test "rejects anything else" do
      for name <- ["A", "1a", "a-b", "a b", "a\n", ""], do: refute(Source.identifier?(name))
    end

    test "rejects an underscore and names starting with one" do
      for name <- ["_", "_x", "__", "_1"], do: refute(Source.identifier?(name), name)
    end

    test "rejects reserved words" do
      reserved = ~w(true false nil when and or not in fn do end catch rescue after else)

      for name <- reserved, do: refute(Source.identifier?(name), name)
    end
  end
end

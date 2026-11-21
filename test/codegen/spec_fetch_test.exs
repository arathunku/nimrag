defmodule Nimrag.Codegen.SpecFetchTest do
  use ExUnit.Case, async: true

  alias Nimrag.Codegen.SpecFetch

  @base_url "https://developer.garmin.com/gc-developer-program/personal/swagger-docs/"
  @script "/component---src-pages-gc-developer-program-personal-swagger-docs-js-0a1b2c3d4e5f.js"

  describe "bundle_url/2" do
    test "resolves the swagger docs script against the host of the base url" do
      html = """
      <html><head><script src="/app-1234.js"></script>
      <script src="#{@script}" async></script></head></html>
      """

      assert SpecFetch.bundle_url(html, @base_url) == "https://developer.garmin.com" <> @script
    end

    test "finds the script of the page named by the base url, not another page's" do
      business_url = "https://developer.garmin.com/gc-developer-program/business/swagger-docs/"
      business = "/component---src-pages-gc-developer-program-business-swagger-docs-js-abc.js"

      html = """
      <script src="#{@script}"></script>
      <script src="#{business}"></script>
      """

      assert SpecFetch.bundle_url(html, business_url) == "https://developer.garmin.com" <> business
      assert SpecFetch.bundle_url(html, @base_url) == "https://developer.garmin.com" <> @script
    end

    test "raises when the page has only the script of another page" do
      business_url = "https://developer.garmin.com/gc-developer-program/business/swagger-docs/"

      assert_raise Mix.Error, ~r/swagger docs script/, fn ->
        SpecFetch.bundle_url(~s(<script src="#{@script}"></script>), business_url)
      end
    end

    test "matches the page path literally, not as a pattern" do
      url = "https://developer.garmin.com/a.b/swagger-docs/"
      lookalike = "/component---src-pages-aXb-swagger-docs-js-1.js"
      script = "/component---src-pages-a.b-swagger-docs-js-2.js"
      html = ~s(<script src="#{lookalike}"></script><script src="#{script}"></script>)

      assert SpecFetch.bundle_url(html, url) == "https://developer.garmin.com" <> script
    end

    test "raises for a base url without a path" do
      assert_raise Mix.Error, ~r/swagger docs script/, fn ->
        SpecFetch.bundle_url(
          ~s(<script src="#{@script}"></script>),
          "https://developer.garmin.com"
        )
      end
    end

    test "ignores the scripts of other pages" do
      html = ~s(<script src="/component---src-pages-other-js-abc.js"></script>)

      assert_raise Mix.Error, ~r/swagger docs script/, fn ->
        SpecFetch.bundle_url(html, @base_url)
      end
    end
  end

  describe "extract_spec/1" do
    defp bundle(literal), do: "var a=1;e.exports=JSON.parse('" <> literal <> "')}},function(){}"

    test "decodes the literal, applying the JS escapes" do
      literal =
        ~S|{"openapi":"3.0.1",\r\n\t"paths":{},"x":"it\'s \\"q\\" é | <>
          ~S"\u" <> ~S|00e9 \\u00e9 a\\\\b \\n"}|

      assert SpecFetch.extract_spec(bundle(literal)) == %{
               "openapi" => "3.0.1",
               "paths" => %{},
               "x" => "it's \"q\" é é é a\\b \n"
             }
    end

    test "a backslash before any other character gives that character" do
      literal = ~S|{"openapi":"3.0.1","paths":{},"x":"a\/b\qc\8"}|

      assert %{"x" => "a/bqc8"} = SpecFetch.extract_spec(bundle(literal))
    end

    test "stops at the first unescaped quote" do
      js = bundle(~S|{"openapi":"3.0.1","paths":{}}|) <> "JSON.parse('not json')"

      assert SpecFetch.extract_spec(js) == %{"openapi" => "3.0.1", "paths" => %{}}
    end

    test "raises when the literal is missing" do
      assert_raise Mix.Error, ~r/JSON\.parse literal/, fn ->
        SpecFetch.extract_spec("e.exports=JSON.parse('{\"other\":1}')")
      end
    end

    test "raises when the literal is not terminated" do
      assert_raise Mix.Error, ~r/not terminated/, fn ->
        SpecFetch.extract_spec(~S|x=JSON.parse('{"openapi":"3.0.1","paths":{}}|)
      end
    end

    test "raises for a unicode escape that is not four hex digits" do
      assert_raise Mix.Error, ~r/unicode escape/, fn ->
        SpecFetch.extract_spec(bundle(~S|{"openapi":"3.0.1","paths":{},"x":"\u-001"}|))
      end
    end

    test "decodes \\xHH to that codepoint" do
      spec = SpecFetch.extract_spec(bundle(~S|{"openapi":"3.0.1","paths":{},"x":"\x41\xe9"}|))

      assert spec["x"] == "Aé"
    end

    test "decodes \\b \\f \\v and \\0 to their control characters, not to the letter" do
      for {escape, byte} <- [
            {~S|\b|, "0x8 "},
            {~S|\f|, "0xC "},
            {~S|\v|, "0xB "},
            {~S|\0|, "0x0"}
          ] do
        error =
          assert_raise Jason.DecodeError, fn ->
            SpecFetch.extract_spec(
              bundle(~S|{"openapi":"3.0.1","paths":{},"x":"| <> escape <> ~S|"}|)
            )
          end

        assert Exception.message(error) =~ byte
      end
    end

    test "raises for a \\0 followed by a digit and for a \\x that is not two hex digits" do
      for escape <- [~S|\01|, ~S|\xZ1|, ~S|\x4|] do
        assert_raise Mix.Error, ~r/unsupported escape/, fn ->
          SpecFetch.extract_spec(
            bundle(~S|{"openapi":"3.0.1","paths":{},"x":"| <> escape <> ~S|"}|)
          )
        end
      end
    end

    test "raises for a legacy octal escape and for a line continuation" do
      for escape <- [~S|\1|, ~S|\7|, "\\\n", "\\\r"] do
        assert_raise Mix.Error, ~r/unsupported escape/, fn ->
          SpecFetch.extract_spec(
            bundle(~S|{"openapi":"3.0.1","paths":{},"x":"| <> escape <> ~S|"}|)
          )
        end
      end
    end

    test "raises for a surrogate unicode escape" do
      assert_raise Mix.Error, ~r/unicode escape/, fn ->
        SpecFetch.extract_spec(bundle(~S|{"openapi":"3.0.1","paths":{},"x":"\ud83d"}|))
      end
    end

    test "raises for a spec without paths" do
      assert_raise Mix.Error, ~r/openapi.*paths/, fn ->
        SpecFetch.extract_spec(bundle(~S|{"openapi":"3.0.1"}|))
      end
    end
  end

  describe "encode/1" do
    test "reproduces the committed personal spec byte for byte" do
      committed = File.read!("priv/specs/personal/openapi.json")

      assert committed |> Jason.decode!() |> SpecFetch.encode() == committed
    end

    test "sorts the keys of big maps inside lists, past the 32 keys maps iterate in order" do
      keys = for i <- 40..1//-1, do: "k" <> String.pad_leading("#{i}", 2, "0")
      spec = %{"list" => [Map.new(keys, &{&1, 1})]}

      printed = spec |> SpecFetch.encode() |> then(&Regex.scan(~r/"k\d\d"/, &1))

      assert List.flatten(printed) == Enum.map(Enum.sort(keys), &~s("#{&1}"))
    end

    test "sorts keys recursively, also inside lists, and ends with a newline" do
      spec = %{"b" => [%{"z" => 1, "a" => %{"y" => 2, "x" => 3}}], "a" => []}

      assert SpecFetch.encode(spec) == """
             {
               "a": [],
               "b": [
                 {
                   "a": {
                     "x": 3,
                     "y": 2
                   },
                   "z": 1
                 }
               ]
             }
             """
    end
  end
end

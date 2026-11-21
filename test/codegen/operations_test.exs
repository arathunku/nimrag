defmodule Nimrag.Codegen.OperationsTest do
  use ExUnit.Case, async: true

  alias Nimrag.ApiHelper
  alias Nimrag.Codegen.Operations
  alias Nimrag.Codegen.Schema
  alias Nimrag.Personal.Client

  defp param(name, location, schema, extra \\ %{}) do
    Map.merge(%{"name" => name, "in" => location, "schema" => schema}, extra)
  end

  defp json(schema), do: %{"200" => %{"content" => %{"application/json" => %{"schema" => schema}}}}
  defp ref(name), do: %{"$ref" => "#/components/schemas/#{name}"}

  defp spec(paths) do
    %{
      "components" => %{
        "schemas" => %{
          "Thing" => %{"type" => "object", "properties" => %{"name" => %{"type" => "string"}}}
        }
      },
      "paths" => Map.new(paths, fn {path, op} -> {path, %{"get" => op}} end)
    }
  end

  @date %{"type" => "string", "format" => "date"}

  defp spec_map,
    do:
      spec([
        {"/things/{day}",
         %{
           "summary" => "Lists things.",
           "description" => "Things of a day.",
           "parameters" => [
             param("day", "path", @date, %{"required" => true, "description" => "The day."}),
             param("asOf", "query", @date, %{"description" => "Cutoff."}),
             param("sortBy", "query", %{"type" => "string", "enum" => ["a", "b"]}, %{
               "description" => "Order."
             }),
             param("tags", "query", %{"type" => "array", "items" => %{"type" => "string"}})
           ],
           "responses" => json(%{"type" => "array", "items" => ref("Thing")})
         }},
        {"/thing/{thingId}",
         %{
           "parameters" => [param("thingId", "path", %{"type" => "integer"})],
           "responses" => json(ref("Thing"))
         }},
        {"/file/{fileId}",
         %{
           "parameters" => [param("fileId", "path", %{"type" => "integer"})],
           "responses" => %{"200" => %{"content" => %{"application/x-zip-compressed" => %{}}}}
         }},
        {"/maybe/{thingId}",
         %{
           "parameters" => [param("thingId", "path", %{"type" => "integer"})],
           "responses" => Map.put(json(ref("Thing")), "204", %{"description" => "No data"})
         }},
        {"/maybes",
         %{
           "responses" =>
             Map.put(json(%{"type" => "array", "items" => ref("Thing")}), "204", %{
               "description" => "No data"
             })
         }},
        {"/maybe-file/{fileId}",
         %{
           "parameters" => [param("fileId", "path", %{"type" => "integer"})],
           "responses" =>
             Map.put(
               %{"200" => %{"content" => %{"application/x-zip-compressed" => %{}}}},
               "204",
               %{"description" => "No data"}
             )
         }}
      ])

  @operations %{
    {"get", "/maybe/{thingId}"} => [name: :maybe, args: ["thingId"]],
    {"get", "/maybes"} => [name: :maybes, args: []],
    {"get", "/maybe-file/{fileId}"} => [name: :maybe_file, args: ["fileId"]],
    {"get", "/things/{day}"} => [name: :things, args: ["day", "asOf"]],
    {"get", "/thing/{thingId}"} => [name: :thing, args: ["thingId"]],
    {"get", "/file/{fileId}"} => [name: :file, args: ["fileId"]]
  }

  @title "Garmin Personal API"

  defp render(spec, operations, prefix), do: Operations.render(spec, operations, prefix, @title)

  defp unique_prefix, do: Module.concat(__MODULE__, "P#{System.unique_integer([:positive])}")

  defp one_op(parameters, args, responses \\ json(ref("Thing"))) do
    {spec([{"/x", %{"parameters" => parameters, "responses" => responses}}]),
     %{{"get", "/x"} => [name: :x, args: args]}}
  end

  setup_all do
    prefix = unique_prefix()
    Code.compile_string(Schema.render(spec_map(), "Thing", prefix, @title))
    Code.compile_string(render(spec_map(), @operations, prefix))
    {:ok, prefix: prefix}
  end

  # Stubs the API: the request is sent to the test, the response is `fun`'s.
  defp stub(prefix, respond) do
    test = self()

    Req.Test.stub(prefix, fn conn ->
      send(test, {:request, conn.request_path, conn.query_string})
      respond.(conn)
    end)

    ApiHelper.client(req_options: [plug: {Req.Test, prefix}])
  end

  describe "generated functions" do
    test "a Date path param and a positional query arg reach the request", %{prefix: prefix} do
      client = stub(prefix, &Req.Test.json(&1, []))

      assert {:ok, [], %Client{}} = prefix.things(client, ~D[2024-04-01], ~D[2024-04-02])
      assert_received {:request, "/things/2024-04-01", "asOf=2024-04-02"}
    end

    test "a nil positional query arg is left out", %{prefix: prefix} do
      client = stub(prefix, &Req.Test.json(&1, []))

      assert {:ok, [], _} = prefix.things(client, "2024-04-01", nil)
      assert_received {:request, "/things/2024-04-01", ""}
    end

    test "an opt reaches the query under its spec name", %{prefix: prefix} do
      client = stub(prefix, &Req.Test.json(&1, []))

      assert {:ok, [], _} =
               prefix.things(client, "2024-04-01", nil, sort_by: "a", tags: ["x", "y"])

      assert_received {:request, "/things/2024-04-01", "sortBy=a&tags=x&tags=y"}
    end

    test "an unknown opt raises", %{prefix: prefix} do
      client = stub(prefix, &Req.Test.json(&1, []))

      assert_raise ArgumentError, ~r/unknown query option :bogus/, fn ->
        prefix.things(client, "2024-04-01", nil, bogus: 1)
      end
    end

    test "an array response decodes to a list of structs", %{prefix: prefix} do
      client = stub(prefix, &Req.Test.json(&1, [%{"name" => "a"}, %{"name" => "b"}]))
      thing = Schema.module_name(prefix, "Thing")

      assert {:ok, [a, b], _} = prefix.things(client, "2024-04-01", nil)
      assert [a, b] == [struct!(thing, name: "a"), struct!(thing, name: "b")]
    end

    test "an object response decodes to a struct and an integer path param is formatted",
         %{prefix: prefix} do
      client = stub(prefix, &Req.Test.json(&1, %{"name" => "a"}))
      thing = Schema.module_name(prefix, "Thing")

      assert {:ok, %{__struct__: ^thing, name: "a"}, _} = prefix.thing(client, 42)
      assert_received {:request, "/thing/42", ""}
    end

    test "the binary response returns its bytes", %{prefix: prefix} do
      client = stub(prefix, &Plug.Conn.send_resp(&1, 200, <<80, 75, 3, 4>>))

      assert {:ok, <<80, 75, 3, 4>>, %Client{}} = prefix.file(client, 7)
      assert_received {:request, "/file/7", ""}
    end

    test "a binary response with another 2xx status is an error", %{prefix: prefix} do
      client = stub(prefix, &Plug.Conn.send_resp(&1, 202, "later"))

      assert {:error, %Req.Response{status: 202}} = prefix.file(client, 7)
    end

    test "a 204 returns nil data and the client", %{prefix: prefix} do
      client = stub(prefix, &Plug.Conn.send_resp(&1, 204, ""))

      assert {:ok, nil, %Client{}} = prefix.maybe(client, 42)
      assert_received {:request, "/maybe/42", ""}
    end

    test "a 204 on a list operation returns nil data and the client", %{prefix: prefix} do
      client = stub(prefix, &Plug.Conn.send_resp(&1, 204, ""))

      assert {:ok, nil, %Client{}} = prefix.maybes(client)
      assert_received {:request, "/maybes", ""}
    end

    test "a 204 on a binary operation is an error", %{prefix: prefix} do
      client = stub(prefix, &Plug.Conn.send_resp(&1, 204, ""))

      assert {:error, %Req.Response{status: 204}} = prefix.maybe_file(client, 7)
    end

    test "_req returns the raw response and the client", %{prefix: prefix} do
      client = stub(prefix, &Req.Test.json(&1, %{"name" => "a"}))

      assert {:ok, %Req.Response{status: 200, body: %{"name" => "a"}}, %Client{}} =
               prefix.thing_req(client, 42)
    end

    test "an error response is returned", %{prefix: prefix} do
      client = stub(prefix, &Plug.Conn.send_resp(&1, 404, "nope"))

      assert {:error, %Req.Response{status: 404}} = prefix.thing(client, 42)
    end
  end

  describe "render/4 source" do
    test "starts with the generated header and documents the module" do
      source = render(spec_map(), @operations, Nimrag.Personal)
      assert String.starts_with?(source, "# Generated by mix nimrag.gen. Do not edit.\n")
      assert source =~ "Garmin Personal API operations, generated from the spec."
    end

    test "names nothing of Personal when the prefix and title are another" do
      source = Operations.render(spec_map(), @operations, Foo.Bar, "Garmin Foo API")

      assert source =~ "defmodule Foo.Bar do"
      assert source =~ "Garmin Foo API operations, generated from the spec."
      assert source =~ "alias Foo.Bar.Client\n"
      assert source =~ "alias Foo.Bar.Schemas.Thing\n"
      refute source =~ "Personal"
    end

    test "documents the summary, description, arguments and options" do
      source = render(spec_map(), @operations, Nimrag.Personal)

      assert source =~ "Lists things."
      assert source =~ "Things of a day."
      assert source =~ "* `day` (date) - The day."
      assert source =~ "* `as_of` (date) - Cutoff."
      assert source =~ "* `:sort_by` (string) - Order. Allowed values: `a`, `b`."
      assert source =~ "* `:tags` (list of string)\n"
    end

    test "documents a param with no schema type as a term" do
      {spec, operations} = one_op([param("blob", "query", %{})], [])
      source = render(spec, operations, Nimrag.Personal)

      assert source =~ "* `:blob` (term)\n"
      assert source =~ "@spec x(Client.t(), keyword())"
    end

    test "writes the specs" do
      source = render(spec_map(), @operations, Nimrag.Personal)

      assert source =~ "@spec file(Client.t(), integer() | String.t(), keyword())"
      assert source =~ "{:ok, binary(), Client.t()} | {:error, term()}"
      assert source =~ "alias Nimrag.Personal.Schemas.Thing\n"
      assert source =~ "{:ok, [Thing.t()], Client.t()}"
      assert source =~ "{:ok, Req.Response.t(), Client.t()} | {:error, term()}"
    end

    test "adds nil to the data type of an operation that lists a 204" do
      source = render(spec_map(), @operations, Nimrag.Personal)

      assert source =~ "@spec maybe(Client.t(), integer() | String.t(), keyword()) ::"
      assert source =~ "{:ok, Thing.t() | nil, Client.t()}"
      assert source =~ "@spec maybes(Client.t(), keyword()) ::"
      assert source =~ "{:ok, [Thing.t()] | nil, Client.t()}"
      assert source =~ "@spec maybe_file(Client.t(), integer() | String.t(), keyword()) ::"
      assert source =~ "{:ok, binary(), Client.t()}"
      refute source =~ "binary() | nil"
    end

    test "types a positional arg by its schema" do
      params = [
        param("name", "query", %{"type" => "string"}),
        param("count", "query", %{"type" => "integer"}),
        param("other", "query", %{"type" => "boolean"})
      ]

      {spec, operations} = one_op(params, ["name", "count", "other"])
      source = render(spec, operations, Nimrag.Personal)

      assert source =~
               "@spec x(Client.t(), Date.t() | String.t(), integer(), term(), keyword())"
    end

    test "is unchanged by the project formatter and deterministic" do
      source = render(spec_map(), @operations, Nimrag.Personal)
      assert source == Nimrag.Codegen.Source.format(source)
      assert source == render(spec_map(), @operations, Nimrag.Personal)
    end

    test "sorts the functions by name" do
      source = render(spec_map(), @operations, Nimrag.Personal)

      positions =
        for name <- ~w(file thing things), do: :binary.match(source, "def #{name}(")

      assert positions == Enum.sort(positions)
    end
  end

  describe "render/4 refusals" do
    test "a query param named like a positional arg" do
      params = [param("day", "path", @date), param("Day", "query", @date)]
      spec = spec([{"/x/{day}", %{"parameters" => params, "responses" => json(ref("Thing"))}}])
      operations = %{{"get", "/x/{day}"} => [name: :x, args: ["day"]]}

      assert_raise ArgumentError, ~r/day.*Day|Day.*day/, fn ->
        render(spec, operations, Nimrag.Personal)
      end
    end

    test "a query param named opts or client" do
      for name <- ["opts", "client"] do
        {spec, operations} = one_op([param(name, "query", %{"type" => "string"})], [])

        assert_raise ArgumentError, ~r/#{name}/, fn ->
          render(spec, operations, Nimrag.Personal)
        end
      end
    end

    test "a response that is neither a ref, a list of refs nor a file" do
      {spec, operations} = one_op([], [], json(%{"type" => "object"}))

      assert_raise ArgumentError, ~r/unsupported 200 response/, fn ->
        render(spec, operations, Nimrag.Personal)
      end
    end

    test "a $ref to a schema the spec does not have" do
      {spec, operations} = one_op([], [], json(ref("Missing")))

      assert_raise ArgumentError, ~r/unsupported \$ref/, fn ->
        render(spec, operations, Nimrag.Personal)
      end
    end

    test "a method other than get, in operations.exs or in the spec" do
      {spec, _operations} = one_op([], [])
      spec = update_in(spec, ["paths", "/x"], &%{"post" => &1["get"]})

      assert_raise ArgumentError, ~r/post \/x.*only get/, fn ->
        render(spec, %{{"post", "/x"} => [name: :x, args: []]}, Nimrag.Personal)
      end

      assert_raise ArgumentError, ~r/post \/x.*only get/, fn ->
        render(spec, %{}, Nimrag.Personal)
      end
    end

    test "a param that is neither a path nor a query param" do
      for location <- ["header", "cookie"] do
        {spec, operations} = one_op([param("X-Trace", location, %{"type" => "string"})], [])

        assert_raise ArgumentError, ~r/get \/x.*"X-Trace".*#{location}/, fn ->
          render(spec, operations, Nimrag.Personal)
        end
      end
    end

    test "a param whose name does not become an identifier" do
      for name <- ["a-b", "1st", "a b", "Ünï"] do
        {spec, operations} = one_op([param(name, "query", %{"type" => "string"})], [])

        assert_raise ArgumentError, ~r/get \/x.*#{name}.*starting with a lowercase letter/u, fn ->
          render(spec, operations, Nimrag.Personal)
        end
      end
    end

    test "a parameter that is a $ref" do
      for args <- [[], ["day"]] do
        {spec, operations} =
          one_op([%{"$ref" => "#/components/parameters/Day"}], args)

        assert_raise ArgumentError, ~r/get \/x.*#\/components\/parameters\/Day/, fn ->
          render(spec, operations, Nimrag.Personal)
        end
      end
    end

    test "a name that is not an identifier" do
      {spec, _} = one_op([], [])

      for name <- [:"Foo Bar", :"1x", :_, :_x, :do, true] do
        assert_raise ArgumentError, ~r/get \/x.*name.*identifier/, fn ->
          render(spec, %{{"get", "/x"} => [name: name, args: []]}, Nimrag.Personal)
        end
      end
    end

    test "args that name a param twice" do
      {spec, operations} = one_op([param("a", "query", @date)], ["a", "a"])

      error =
        assert_raise ArgumentError, ~r/get \/x.*"a".*more than once/, fn ->
          render(spec, operations, Nimrag.Personal)
        end

      refute Exception.message(error) =~ "is not a parameter"
    end

    test "an entry without a name or without args" do
      {spec, _} = one_op([], [])

      for entry <- [[args: []], [name: :x], [], [name: "x", args: []], [name: :x, args: "a"]] do
        assert_raise ArgumentError, ~r/get \/x.*name.*args/, fn ->
          render(spec, %{{"get", "/x"} => entry}, Nimrag.Personal)
        end
      end
    end

    test "args that do not start with the path params in path order" do
      params = [param("a", "path", @date), param("b", "path", @date), param("c", "query", @date)]
      spec = spec([{"/x/{a}/{b}", %{"parameters" => params, "responses" => json(ref("Thing"))}}])

      for args <- [["b", "a"], ["c", "a", "b"]] do
        operations = %{{"get", "/x/{a}/{b}"} => [name: :x, args: args]}

        assert_raise ArgumentError, ~r/get \/x\/\{a\}\/\{b\}.*path order/, fn ->
          render(spec, operations, Nimrag.Personal)
        end
      end

      operations = %{{"get", "/x/{a}/{b}"} => [name: :x, args: ["a", "b", "c"]]}
      assert render(spec, operations, Nimrag.Personal) =~ "def x(client, a, b, c, opts"
    end

    test "a parameter without a name or a location" do
      for param <- [%{"name" => "x"}, %{"in" => "query"}, %{}] do
        {spec, operations} = one_op([param], [])

        assert_raise ArgumentError, ~r/get \/x: parameter .* needs a name and an in/, fn ->
          render(spec, operations, Nimrag.Personal)
        end
      end
    end

    test "a path param that is not a placeholder of the URL, in args or not" do
      for args <- [["id"], []] do
        {spec, operations} = one_op([param("id", "path", %{"type" => "integer"})], args)

        assert_raise ArgumentError, ~r/get \/x: path param "id" is not in the URL/, fn ->
          render(spec, operations, Nimrag.Personal)
        end
      end
    end

    test "two operations with the same name" do
      {spec, _} = one_op([], [])
      spec = put_in(spec, ["paths", "/y"], spec["paths"]["/x"])

      operations = %{
        {"get", "/x"} => [name: :x, args: []],
        {"get", "/y"} => [name: :x, args: []]
      }

      assert_raise ArgumentError, ~r/same name/, fn ->
        render(spec, operations, Nimrag.Personal)
      end
    end
  end
end

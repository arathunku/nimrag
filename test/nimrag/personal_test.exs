defmodule Nimrag.PersonalTest do
  @moduledoc """
  Calls every operation of `operations.exs` on the generated `Nimrag.Personal` against a response
  built from the spec, so it proves the decoders agree with the spec, not with Garmin.

  To test against a real response, save its JSON body as `test/fixtures/personal/<name>.json`
  (`<name>` is the function name, e.g. `daily_sleep.json`): it replaces the synthesized body.
  An operation answering with a file (`download_activity`) has no fixture: its body is bytes,
  not JSON.

  The spec is read with `Nimrag.Codegen.load_spec/1`, so the operations see the same spec,
  overrides included, the code was generated from.
  """
  use ExUnit.Case, async: true

  import Nimrag.ApiHelper

  alias Nimrag.Codegen
  alias Nimrag.Codegen.Schema
  alias Nimrag.Personal.Client
  alias Nimrag.Personal.Schemas.FitnessAgeDTO
  alias Nimrag.SpecSample

  @target Codegen.targets()["personal"]
  @spec_data Codegen.load_spec(@target)
  @external_resource @target.spec
  @external_resource @target.overrides
  @external_resource @target.operations
  @zip_bytes <<80, 75, 3, 4>>

  {operations, _binding} = Code.eval_file(@target.operations)

  for {{"get", path}, config} <- Enum.sort(operations) do
    name = Keyword.fetch!(config, :name)
    operation = @spec_data["paths"][path]["get"]
    params = Map.new(Map.get(operation, "parameters", []), &{&1["name"], &1})

    # [{param, value}] in the order of the positional arguments
    args =
      for arg <- config[:args] do
        param = params[arg]

        value =
          case param["schema"] do
            %{"type" => "integer"} -> 123
            %{"format" => "date"} -> ~D[2026-01-02]
            _ -> "string"
          end

        {param, value}
      end

    request_path =
      Regex.replace(~r/\{([^}]+)\}/, path, fn _, arg ->
        {_param, value} = Enum.find(args, fn {param, _} -> param["name"] == arg end)
        to_string(value)
      end)

    query =
      for {%{"in" => "query", "name" => n}, value} <- args, into: %{}, do: {n, to_string(value)}

    values = Enum.map(args, &elem(&1, 1))

    [{content_type, media}] = Map.to_list(operation["responses"]["200"]["content"])

    expected =
      case media["schema"] do
        nil ->
          :binary

        %{"$ref" => ref} ->
          {:one, Schema.module_name(@target.prefix, Schema.ref_name!(ref, @spec_data)),
           media["schema"]}

        %{"type" => "array", "items" => %{"$ref" => ref}} = schema ->
          {:list, Schema.module_name(@target.prefix, Schema.ref_name!(ref, @spec_data)), schema}
      end

    synthesized =
      case expected do
        :binary -> @zip_bytes
        {_, _, schema} -> SpecSample.body(@spec_data, schema)
      end

    test "#{name}" do
      body =
        body(unquote(name), unquote(Macro.escape(synthesized)), unquote(Macro.escape(expected)))

      Req.Test.stub(Nimrag.Api, fn conn ->
        assert conn.request_path == unquote(request_path)

        assert Map.take(conn.query_params, unquote(Map.keys(query))) ==
                 unquote(Macro.escape(query))

        case unquote(Macro.escape(expected)) do
          :binary ->
            conn
            |> Plug.Conn.put_resp_content_type(unquote(content_type))
            |> Plug.Conn.send_resp(200, body)

          _ ->
            Req.Test.json(conn, body)
        end
      end)

      result = apply(Nimrag.Personal, unquote(name), [client() | unquote(Macro.escape(values))])

      assert_decoded(unquote(name), unquote(Macro.escape(expected)), result)
    end
  end

  describe "the body of an operation" do
    @describetag :tmp_dir

    test "is the fixture when there is one", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "daily_sleep.json"), ~s({"real": true}))

      assert body(:daily_sleep, %{"synthesized" => true}, {:one, nil, nil}, &fixture(&1, dir)) ==
               %{"real" => true}
    end

    test "is the synthesized one without a fixture", %{tmp_dir: dir} do
      assert body(:daily_sleep, %{"synthesized" => true}, {:one, nil, nil}, &fixture(&1, dir)) ==
               %{"synthesized" => true}
    end

    test "is never a fixture for a binary operation", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "download_activity.json"), ~s({"real": true}))

      assert body(:download_activity, @zip_bytes, :binary, &fixture(&1, dir)) == @zip_bytes
    end
  end

  test "daily_hrv has no data on a 204" do
    Req.Test.stub(Nimrag.Api, &Plug.Conn.send_resp(&1, 204, ""))

    assert {:ok, nil, %Client{}} = Nimrag.Personal.daily_hrv(client(), ~D[2026-01-02])
  end

  describe "responses with the nulls Garmin sends" do
    defp stub_json(body), do: Req.Test.stub(Nimrag.Api, &Req.Test.json(&1, body))

    test "daily_stress decodes null values of the values map" do
      stub_json([%{"values" => %{"overallStressLevel" => 40, "highStress" => nil}}])

      assert {:ok, [item], %Client{}} =
               Nimrag.Personal.daily_stress(client(), ~D[2026-01-02], ~D[2026-01-03])

      assert item.values == %{"overallStressLevel" => 40, "highStress" => nil}
    end

    test "daily_heart_rate decodes null and number items of its rows" do
      stub_json(%{
        "heartRateValues" => [[1_700_000_000_000, 61], [1_700_000_060_000, nil]],
        "abnormalHRValuesArray" => [[1_700_000_000_000, nil]]
      })

      assert {:ok, data, %Client{}} = Nimrag.Personal.daily_heart_rate(client(), ~D[2026-01-02])
      assert data.heart_rate_values == [[1_700_000_000_000, 61], [1_700_000_060_000, nil]]
      assert data.abnormal_hr_values_array == [[1_700_000_000_000, nil]]
    end

    test "daily_spo2 decodes null, int and float items of its rows" do
      stub_json(%{
        "spO2HourlyAverages" => [[1_700_000_000_000, 95.5, nil]],
        "monitoringEnvironmentValues" => [[1, 2.5]],
        "spO2SingleValues" => [[1_700_000_000_000, nil]]
      })

      assert {:ok, data, %Client{}} = Nimrag.Personal.daily_spo2(client(), ~D[2026-01-02])
      assert data.sp_o2_hourly_averages == [[1_700_000_000_000, 95.5, nil]]
      assert data.monitoring_environment_values == [[1, 2.5]]
      assert data.sp_o2_single_values == [[1_700_000_000_000, nil]]
    end

    test "daily_body_battery decodes number items of its rows" do
      stub_json([%{"bodyBatteryValuesArray" => [[1_700_000_000_000, 80]]}])

      assert {:ok, [report], %Client{}} =
               Nimrag.Personal.daily_body_battery(client(), ~D[2026-01-02], ~D[2026-01-03])

      assert report.body_battery_values_array == [[1_700_000_000_000, 80]]
    end
  end

  describe "responses the spec describes wrongly or incompletely" do
    test "fitness_age decodes the single object Garmin sends" do
      stub_json(%{
        "chronologicalAge" => 40,
        "components" => %{},
        "fitnessAge" => 35.5,
        "lastUpdated" => "2026-01-02",
        "previousFitnessAge" => 36.0
      })

      assert {:ok, %FitnessAgeDTO{chronological_age: 40, fitness_age: 35.5}, %Client{}} =
               Nimrag.Personal.fitness_age(client(), ~D[2026-01-02])
    end

    test "daily_sleep decodes retro and the calendarDate to a Date" do
      stub_json(%{"retro" => true, "calendarDate" => "2026-01-02"})

      assert {:ok, sleep, %Client{}} = Nimrag.Personal.daily_sleep(client(), ~D[2026-01-02])
      assert sleep.retro == true
      assert sleep.calendar_date == ~D[2026-01-02]
    end

    test "effective_weight_goals keeps the datetime updateDate as the string" do
      stub_json(%{"userGoals" => [%{"updateDate" => "2026-01-02T10:11:12.0"}]})

      assert {:ok, %{user_goals: [goal]}, %Client{}} =
               Nimrag.Personal.effective_weight_goals(client(), ~D[2026-01-01], ~D[2026-01-02])

      assert goal.update_date == "2026-01-02T10:11:12.0"
    end
  end

  describe "Local date-times, the user's wall-clock time" do
    test "daily_sleep decodes epoch milliseconds to the wall-clock time, GMT ones stay UTC" do
      stub_json(%{
        "sleepStartTimestampLocal" => 1_712_010_600_000,
        "sleepStartTimestampGMT" => 1_712_010_600_000
      })

      assert {:ok, sleep, %Client{}} = Nimrag.Personal.daily_sleep(client(), ~D[2026-01-02])
      assert sleep.sleep_start_timestamp_local == ~N[2024-04-01 22:30:00.000]
      assert sleep.sleep_start_timestamp_gmt == ~U[2024-04-01 22:30:00.000Z]
    end

    test "daily_body_battery decodes a zoneless string to the wall-clock time" do
      stub_json([%{"startTimestampLocal" => "2026-01-02T23:10:00.0"}])

      assert {:ok, [report], %Client{}} =
               Nimrag.Personal.daily_body_battery(client(), ~D[2026-01-02], ~D[2026-01-03])

      assert report.start_timestamp_local == ~N[2026-01-02 23:10:00.0]
    end
  end

  defp body(name, synthesized, expected, lookup \\ &fixture/1)
  defp body(_name, synthesized, :binary, _lookup), do: synthesized

  defp body(name, synthesized, _expected, lookup) do
    case lookup.(name) do
      {:ok, real} -> real
      :none -> synthesized
    end
  end

  defp assert_decoded(_name, :binary, result) do
    assert {:ok, @zip_bytes, %Client{}} = result
  end

  defp assert_decoded(name, {kind, module, _schema}, result) do
    case result do
      {:ok, data, %Client{}} ->
        assert_shape(kind, module, data)

      {:error, %Nimrag.Error{reason: {:invalid_response, error, body}}} ->
        flunk(rejected(name, module, error, body))

      other ->
        flunk("#{name} returned #{inspect(other, limit: :infinity)}")
    end
  end

  defp assert_shape(:one, module, data), do: assert(%{__struct__: ^module} = data)

  defp assert_shape(:list, module, data) do
    assert [_ | _] = data
    assert Enum.all?(data, &match?(%{__struct__: ^module}, &1))
  end

  defp rejected(name, module, error, body) do
    """
    #{name}: #{inspect(module)} rejected its response.
    error: #{inspect(error, limit: :infinity)}
    body: #{inspect(body, limit: :infinity)}
    """
  end
end

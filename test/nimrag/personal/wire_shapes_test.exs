defmodule Nimrag.Personal.WireShapesTest do
  @moduledoc """
  Bodies that mirror shapes seen live, with synthetic values, decoded by the generated schemas.
  """
  use ExUnit.Case, async: true

  alias Nimrag.Personal.Schemas.DailyHeartRateDTO
  alias Nimrag.Personal.Schemas.UserGoalDTO

  test "DailyHeartRateDTO takes a plain calendarDate and zoneless timestamp strings" do
    body = %{
      "calendarDate" => "2026-11-20",
      "startTimestampLocal" => "2024-04-05T22:00:00.0",
      "startTimestampGMT" => "2024-04-05T20:00:00.0"
    }

    assert {:ok, dto} = DailyHeartRateDTO.from_api_response(body)
    assert dto.calendar_date == ~D[2026-11-20]
    assert dto.start_timestamp_local == "2024-04-05T22:00:00.0"
    assert dto.start_timestamp_gmt == "2024-04-05T20:00:00.0"
  end

  test "UserGoalDTO takes a datetime string in updateDate and keeps it, like createDate" do
    body = %{"createDate" => "2026-11-19T10:00:00.0", "updateDate" => "2026-11-20T10:00:00.0"}

    assert {:ok, dto} = UserGoalDTO.from_api_response(body)
    assert dto.update_date == "2026-11-20T10:00:00.0"
    assert dto.create_date == "2026-11-19T10:00:00.0"
  end
end

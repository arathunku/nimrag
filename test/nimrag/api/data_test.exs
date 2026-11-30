defmodule Nimrag.Api.DataTest do
  use ExUnit.Case, async: true

  import Nimrag.Api.Data
  import Schematic

  describe "number/0" do
    test "accepts integers and floats unchanged" do
      assert {:ok, 3} = unify(number(), 3)
      assert {:ok, 3.5} = unify(number(), 3.5)
    end

    test "rejects non-numbers" do
      assert {:error, _} = unify(number(), "3")
    end

    test "dumps numbers unchanged" do
      assert {:ok, 3} = dump(number(), 3)
    end
  end

  describe "date/0" do
    test "parses a bare date" do
      assert {:ok, ~D[2026-11-20]} = unify(date(), "2026-11-20")
    end

    test "takes the date part of a zoneless datetime with a fraction" do
      assert {:ok, ~D[2026-11-20]} = unify(date(), "2026-11-20T10:00:00.0")
    end

    test "takes the date part of a datetime without a fraction" do
      assert {:ok, ~D[2026-11-20]} = unify(date(), "2026-11-20T10:00:00")
    end

    test "takes the date part as written when there is an offset" do
      assert {:ok, ~D[2026-11-20]} = unify(date(), "2026-11-20T23:30:00.5+05:00")
      assert {:ok, ~D[2026-11-20]} = unify(date(), "2026-11-20T01:00:00Z")
    end

    test "rejects garbage" do
      assert {:error, _} = unify(date(), "yesterday-ish")
      assert {:error, _} = unify(date(), "2026-11-20 garbage")
      assert {:error, _} = unify(date(), "2026-13-45T10:00:00")
      assert {:error, _} = unify(date(), 20_261_120)
    end

    test "dumps a Date as ISO8601" do
      assert {:ok, "2026-11-20"} = dump(date(), ~D[2026-11-20])
    end
  end

  describe "datetime/0" do
    test "parses ISO8601 with an offset into UTC" do
      assert {:ok, ~U[2024-04-01 10:00:00.5Z]} = unify(datetime(), "2024-04-01T12:00:00.5+02:00")
    end

    test "parses ISO8601 without an offset as UTC" do
      assert {:ok, ~U[2024-04-01 12:00:00.031Z]} = unify(datetime(), "2024-04-01T12:00:00.031")
    end

    test "parses integer epoch milliseconds" do
      assert {:ok, ~U[2024-04-01 12:00:00.000Z]} = unify(datetime(), 1_711_972_800_000)
    end

    test "rejects garbage strings" do
      assert {:error, _} = unify(datetime(), "yesterday-ish")
    end

    test "rejects floats" do
      assert {:error, _} = unify(datetime(), 1.5)
    end

    test "dumps a DateTime as ISO8601" do
      assert {:ok, "2024-04-01T12:00:00Z"} = dump(datetime(), ~U[2024-04-01 12:00:00Z])
    end
  end

  describe "naive_datetime/0" do
    test "parses ISO8601 without an offset as the wall-clock time" do
      assert {:ok, ~N[2024-04-01 23:10:00.0]} = unify(naive_datetime(), "2024-04-01T23:10:00.0")
      assert {:ok, ~N[2024-04-01 23:10:00]} = unify(naive_datetime(), "2024-04-01T23:10:00")
    end

    test "keeps the wall-clock time as written when there is an offset" do
      assert {:ok, ~N[2024-04-01 23:10:00.5]} =
               unify(naive_datetime(), "2024-04-01T23:10:00.5+05:00")

      assert {:ok, ~N[2024-04-01 23:10:00]} = unify(naive_datetime(), "2024-04-01T23:10:00Z")
    end

    test "parses integer epoch milliseconds as the wall-clock time" do
      assert {:ok, ~N[2024-04-01 12:00:00.000]} = unify(naive_datetime(), 1_711_972_800_000)
    end

    test "rejects garbage strings" do
      assert {:error, _} = unify(naive_datetime(), "yesterday-ish")
    end

    test "rejects floats" do
      assert {:error, _} = unify(naive_datetime(), 1.5)
    end

    test "dumps a NaiveDateTime as ISO8601" do
      assert {:ok, "2024-04-01T12:00:00"} = dump(naive_datetime(), ~N[2024-04-01 12:00:00])
    end
  end

  describe "time/0" do
    test "parses HH:MM" do
      assert {:ok, ~T[06:30:00]} = unify(time(), "06:30")
    end

    test "parses HH:MM:SS" do
      assert {:ok, ~T[06:30:15]} = unify(time(), "06:30:15")
    end

    test "rejects garbage strings" do
      assert {:error, _} = unify(time(), "25:99")
      assert {:error, _} = unify(time(), 630)
    end

    test "dumps a Time as ISO8601" do
      assert {:ok, "06:30:15"} = dump(time(), ~T[06:30:15])
    end
  end
end

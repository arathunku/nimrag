defmodule Nimrag.ApiHelperTest do
  use ExUnit.Case, async: true

  alias Nimrag.ApiHelper

  describe "fixture/2" do
    @describetag :tmp_dir

    test "decodes the JSON file named after the operation", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "activity.json"), ~s({"activityId": 1}))

      assert ApiHelper.fixture(:activity, dir) == {:ok, %{"activityId" => 1}}
    end

    test "is :none when there is no such file", %{tmp_dir: dir} do
      assert ApiHelper.fixture(:activity, dir) == :none
    end

    test "raises naming the file when it cannot be read", %{tmp_dir: dir} do
      File.mkdir_p!(Path.join(dir, "activity.json"))

      file = Path.join(dir, "activity.json")
      message = ~s(could not read "#{file}": illegal operation on a directory)

      assert_raise File.Error, message, fn -> ApiHelper.fixture(:activity, dir) end
    end

    test "raises on a file that is not JSON", %{tmp_dir: dir} do
      File.write!(Path.join(dir, "activity.json"), "nope")

      assert_raise Jason.DecodeError, fn -> ApiHelper.fixture(:activity, dir) end
    end
  end
end

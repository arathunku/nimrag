# Fixes for bugs of Garmin's openapi.json, applied by Nimrag.Codegen.load_spec/1.
#
# The format and its caveats are documented at Nimrag.Codegen.load_spec/1.
[
  # The schema describes the Java LocalTime as an object of hour/minute/second/nano, but its
  # own example is the string "18:59" and its description speaks of hours and minutes in 24h
  # format. Assumed from those, not checked against a real response: the example is the wire
  # format, so the schema becomes a time string.
  {["components", "schemas", "LocalTime"],
   {:replace,
    %{
      "type" => "string",
      "format" => "time",
      "description" =>
        "The ending time of the period this meal occupies every day. Some meals might not " <>
          "have set time periods, so this value may be null. If set, the value must be in 24h " <>
          "format and should only include hours and minutes and have no date component. If any " <>
          "time unit smaller than minutes is included, it will be truncated.",
      "example" => "18:59"
    }}},

  # The schema describes Garmin's Java ConnectDate as an object of date/localDate, but
  # dailyHeartRate's calendarDate is a plain "yyyy-MM-dd" string. Checked live: it was
  # "2026-11-20", and decoding it as an object failed. The other ConnectDate fields are assumed
  # to be the same, and Nimrag.Api.Data.date/0 also tolerates an ISO8601 datetime string.
  {["components", "schemas", "ConnectDate"],
   {:replace,
    %{"type" => "string", "format" => "date", "description" => "Calendar date, yyyy-MM-dd."}}},

  # Same Java type family as ConnectDate: assumed to be a zoneless string such as
  # "2024-04-05T22:00:00.0", from connectapi fixtures of the same backend. Not checked against a
  # Personal API response. It stays a string: the fields using it mix *TimestampGMT (UTC, but
  # sent without a zone) with *TimestampLocal and other user-local times, and the type can't
  # tell them apart, so converting to a UTC DateTime would be wrong for the local ones.
  {["components", "schemas", "ConnectTimestamp"],
   {:replace,
    %{
      "type" => "string",
      "description" =>
        "Timestamp as a zoneless ISO8601 string, e.g. 2024-04-05T22:00:00.0; UTC for *GMT " <>
          "fields, user-local for *Local fields."
    }}},

  # The example of the schema is not JSON (`"value",5000` has a comma where a colon belongs).
  # The object the properties describe is the real shape, so the bad example is dropped and
  # the shape is built from the properties.
  {["components", "schemas", "MovementV2DTO", "example"], :delete},

  # The spec says every value of the map is a number. Checked live: dailyStress sends `null` for
  # some values, which failed the whole response. `nullable` is OpenAPI 3.0's own keyword.
  {[
     "components",
     "schemas",
     "MultiValueWellnessChartItemDTO",
     "properties",
     "values",
     "additionalProperties"
   ], {:replace, %{"type" => "number", "nullable" => true}}},

  # The inner arrays are rows of `[timestamp, reading, ...]`, but the spec types their items as
  # `{"type": "object"}`. Checked live: they are ints and floats, and some are `null`. `number`
  # accepts both. Only the inner `items` is replaced, the
  # descriptions stay.
  #
  # Checked live (ints and nulls): DailyHeartRateDTO.heartRateValues.
  {[
     "components",
     "schemas",
     "DailyHeartRateDTO",
     "properties",
     "heartRateValues",
     "items",
     "items"
   ], {:replace, %{"type" => "number", "nullable" => true}}},

  # Checked live (ints, floats and nulls): spO2HourlyAverages.
  {[
     "components",
     "schemas",
     "DailySpO2AndAcclimationDTO",
     "properties",
     "spO2HourlyAverages",
     "items",
     "items"
   ], {:replace, %{"type" => "number", "nullable" => true}}},

  # Checked live (ints and floats): monitoringEnvironmentValues.
  {[
     "components",
     "schemas",
     "DailySpO2AndAcclimationDTO",
     "properties",
     "monitoringEnvironmentValues",
     "items",
     "items"
   ], {:replace, %{"type" => "number", "nullable" => true}}},

  # Checked live (ints): bodyBatteryValuesArray.
  {[
     "components",
     "schemas",
     "BodyBatteryDailyReportDTO",
     "properties",
     "bodyBatteryValuesArray",
     "items",
     "items"
   ], {:replace, %{"type" => "number", "nullable" => true}}},

  # Not seen populated live: assumed to be the same row format as the arrays above. The
  # description of spO2SingleValues says each inner array is a row described by a descriptor
  # list; that of abnormalHRValuesArray only says these are raw readings, so it is a guess.
  {[
     "components",
     "schemas",
     "DailyHeartRateDTO",
     "properties",
     "abnormalHRValuesArray",
     "items",
     "items"
   ], {:replace, %{"type" => "number", "nullable" => true}}},
  {[
     "components",
     "schemas",
     "DailySpO2AndAcclimationDTO",
     "properties",
     "spO2SingleValues",
     "items",
     "items"
   ], {:replace, %{"type" => "number", "nullable" => true}}},

  # The spec says this endpoint answers with an array of FitnessAgeDTO. Checked live on
  # 2026-11-30: Garmin answers with a single object (chronologicalAge, components, fitnessAge,
  # lastUpdated, previousFitnessAge).
  {[
     "paths",
     "/fitnessage-service/fitnessage/v2/{calendarDate}",
     "get",
     "responses",
     "200",
     "content",
     "application/json",
     "schema"
   ], {:replace, %{"$ref" => "#/components/schemas/FitnessAgeDTO"}}},

  # The spec types updateDate as ConnectDate (a date), but its description says "Date and
  # time". Checked live on 2026-11-30: Garmin sends a datetime like 9999-99-99T99:99:99.9,
  # exactly like createDate, which the spec types as ConnectTimestamp. Same shape as createDate.
  {["components", "schemas", "UserGoalDTO", "properties", "updateDate"],
   {:replace,
    %{
      "allOf" => [%{"$ref" => "#/components/schemas/ConnectTimestamp"}],
      "description" => "Date and time when the goal was last updated."
    }}},

  # The spec says a plain string. Its own description says yyyy-MM-dd, and checked live on
  # 2026-11-30 that is what Garmin sends, so it decodes to a Date like daily_steps' calendarDate.
  {["components", "schemas", "DailySleepDTO", "properties", "calendarDate"],
   {:replace,
    %{
      "type" => "string",
      "format" => "date",
      "description" => "Calendar date the sleep is associated with, in yyyy-MM-dd format."
    }}},

  # The keys below are in live responses but not in the spec, so the decoders dropped them.
  # Checked live on 2026-11-30: only key paths and JSON types were looked at, never values.
  # `{:merge, ...}` raises once Garmin declares a key itself: then remove it from here.
  #
  # Seen in daily_sleep and daily_sleep_summaries.
  {["components", "schemas", "DailySleepDTO", "properties"],
   {:merge,
    %{
      "retro" => %{
        "type" => "boolean",
        "description" => "Not in Garmin's spec; seen in live responses."
      }
    }}},

  # Seen in activity, at metadataDTO.userInfoDto.
  {["components", "schemas", "UserInfoDto", "properties"],
   {:merge,
    %{
      "userPro" => %{
        "type" => "boolean",
        "description" => "Not in Garmin's spec; seen in live responses."
      }
    }}},

  # Seen in daily_summaries, at data[].hydration.
  {["components", "schemas", "HydrationV2DTO", "properties"],
   {:merge,
    %{
      "consumedInMl" => %{
        "type" => "integer",
        "description" => "Not in Garmin's spec; seen in live responses."
      }
    }}},

  # Seen in daily_user_summary, at bodyBatteryActivityEventList[]. eventUpdateTimeGmt is a
  # zoneless GMT string like 9999-99-99T99:99:99, which the UTC DateTime decoding handles.
  {["components", "schemas", "BodyBatteryActivityEventDTO", "properties"],
   {:merge,
    %{
      "activityId" => %{
        "type" => "integer",
        "description" => "Not in Garmin's spec; seen in live responses."
      },
      "activityName" => %{
        "type" => "string",
        "description" => "Not in Garmin's spec; seen in live responses."
      },
      "activityType" => %{
        "type" => "string",
        "description" => "Not in Garmin's spec; seen in live responses."
      },
      "deviceId" => %{
        "type" => "integer",
        "description" => "Not in Garmin's spec; seen in live responses."
      },
      "eventUpdateTimeGmt" => %{
        "type" => "string",
        "format" => "date-time",
        "description" => "Not in Garmin's spec; seen in live responses."
      }
    }}},

  # Seen in daily_vo2_max, at generic.
  {["components", "schemas", "VO2MaxDTO", "properties"],
   {:merge,
    %{
      "sport" => %{
        "type" => "string",
        "description" => "Not in Garmin's spec; seen in live responses."
      },
      "subSport" => %{
        "type" => "string",
        "description" => "Not in Garmin's spec; seen in live responses."
      }
    }}},

  # Seen in weight_summaries, at dailyWeightSummaries[].latestWeight.
  {["components", "schemas", "DateWeightDTO", "properties"],
   {:merge,
    %{
      "samplePk" => %{
        "type" => "integer",
        "description" => "Not in Garmin's spec; seen in live responses."
      },
      "sourceType" => %{
        "type" => "string",
        "description" => "Not in Garmin's spec; seen in live responses."
      }
    }}}
]

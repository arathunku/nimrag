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
  {["components", "schemas", "MovementV2DTO", "example"], :delete}
]

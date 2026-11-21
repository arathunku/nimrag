# Names the operations of openapi.json for the generator (mix nimrag.gen personal).
#
# Evaluates to %{{method, path} => [name: atom, args: [param]]}. `name` is the function
# generated for the operation. `args` lists, by their name in the spec, the parameters that
# become positional arguments: every path param in path order, then the query params worth
# requiring. The other query params are options of the function.
%{
  {"get", "/activity-service/activity/activityTypes/simple"} => [name: :activity_types, args: []],
  {"get", "/activity-service/activity/{activityId}"} => [name: :activity, args: ["activityId"]],
  {"get", "/activity-service/activity/{activityId}/workouts"} => [
    name: :activity_workouts,
    args: ["activityId"]
  ],
  {"get", "/activitylist-service/activities/search/activities"} => [
    name: :search_activities,
    args: []
  ],
  {"get", "/biometric-service/heartRateZones/v2"} => [name: :heart_rate_zones, args: []],
  {"get", "/download-service/files/activity/{activityId}"} => [
    name: :download_activity,
    args: ["activityId"]
  ],
  {"get", "/fitnessage-service/fitnessage/v2/{calendarDate}"} => [
    name: :fitness_age,
    args: ["calendarDate"]
  ],
  {"get", "/goal-service/goal/user/effective/weightgoal/{startDate}/{endDate}"} => [
    name: :effective_weight_goals,
    args: ["startDate", "endDate"]
  ],
  {"get", "/hrv-service/hrv/{calendarDate}"} => [name: :daily_hrv, args: ["calendarDate"]],
  {"get", "/hrv-service/hrv/daily/{fromDate}/{toDate}"} => [
    name: :daily_hrv_summaries,
    args: ["fromDate", "toDate"]
  ],
  {"get", "/metrics-service/metrics/maxmet/daily/{startDate}/{endDate}"} => [
    name: :daily_vo2_max,
    args: ["startDate", "endDate"]
  ],
  {"get", "/nutrition-service/food/logs/{date}"} => [name: :daily_food_logs, args: ["date"]],
  {"get", "/periodichealth-service/menstrualcycle/summary/{calendarDate}"} => [
    name: :menstrual_cycle_summary,
    args: ["calendarDate"]
  ],
  {"get", "/periodichealth-service/menstrualcycle/dayview/{calendarDate}"} => [
    name: :menstrual_cycle_day_view,
    args: ["calendarDate", "todayDate"]
  ],
  {"get", "/sleep-service/sleep/dailySleep"} => [name: :daily_sleep, args: ["date"]],
  {"get", "/sleep-service/sleep/dailySleepSummariesByDate"} => [
    name: :daily_sleep_summaries,
    args: ["startDate", "endDate"]
  ],
  {"get", "/userprofile-service/userprofile/settings"} => [
    name: :user_profile_settings,
    args: []
  ],
  {"get", "/usersummary-service/stats/hydration/daily/{startDate}/{endDate}"} => [
    name: :daily_hydration,
    args: ["startDate", "endDate"]
  ],
  {"get", "/usersummary-service/stats/steps/daily/{startDate}/{endDate}"} => [
    name: :daily_steps,
    args: ["startDate", "endDate"]
  ],
  {"get", "/usersummary-service/stats/stress/daily/{startDate}/{endDate}"} => [
    name: :daily_stress,
    args: ["startDate", "endDate"]
  ],
  {"get", "/usersummary-service/usersummary/daily"} => [
    name: :daily_user_summary,
    args: ["calendarDate"]
  ],
  {"get", "/usersummary-service/v2/dailysummaries"} => [
    name: :daily_summaries,
    args: ["startDate", "endDate"]
  ],
  {"get", "/weight-service/weight/all/{startDate}/{endDate}"} => [
    name: :weight_entries,
    args: ["startDate", "endDate"]
  ],
  {"get", "/weight-service/weight/range/{startDate}/{endDate}"} => [
    name: :weight_summaries,
    args: ["startDate", "endDate"]
  ],
  {"get", "/wellness-service/wellness/bodyBattery/reports/daily"} => [
    name: :daily_body_battery,
    args: ["startDate", "endDate"]
  ],
  {"get", "/wellness-service/wellness/daily/spo2acclimation/{calendarDate}"} => [
    name: :daily_spo2,
    args: ["calendarDate"]
  ],
  {"get", "/wellness-service/wellness/dailyHeartRate"} => [
    name: :daily_heart_rate,
    args: ["date"]
  ],
  {"get", "/wellnessactivity-service/activity/summary/range/{fromDate}/{untilDate}"} => [
    name: :wellness_activity_summaries,
    args: ["fromDate", "untilDate"]
  ]
}

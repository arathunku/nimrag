# Nimrag

[![Actions Status](https://github.com/arathunku/nimrag/actions/workflows/elixir-build-and-test.yml/badge.svg)](https://github.com/arathunku/nimrag/actions/workflows/elixir-build-and-test.yml)
[![Hex.pm](https://img.shields.io/hexpm/v/nimrag.svg?style=flat)](https://hex.pm/packages/nimrag)
[![Documentation](https://img.shields.io/badge/hex-docs-lightgreen.svg?style=flat)](https://hexdocs.pm/nimrag)
[![License](https://img.shields.io/hexpm/l/nimrag.svg?style=flat)](https://github.com/arathunku/nimrag/blob/main/LICENSE.md)

<!-- @moduledoc -->

Use Garmin's [Personal API](https://developer.garmin.com/gc-developer-program/personal/personal-api)
from Elixir. Fetch activities, sleep, steps, HRV and more.

Every endpoint and schema in Garmin's
[Personal API spec](https://developer.garmin.com/gc-developer-program/personal/swagger-docs/)
is covered. The client and its structs are generated from that spec.

## Installation

Add Nimrag to your dependencies in `mix.exs`:

```elixir
def deps do
  [
    {:nimrag, "~> 0.2.0"}
  ]
end
```

To use it from Livebook, see [this example](./examples/basic.livemd).

## Usage

### API key

Create a Personal API key in
[Garmin Connect](https://connect.garmin.com/app/settings/personalApiToken). Nimrag exchanges
the key for a short-lived bearer token. When less than an hour of the token remains, Nimrag
refreshes it before the next request.

`Nimrag.Personal.Credentials.api_key/1` finds the key in one of these places, in order:

1. The `GARMIN_PERSONAL_API_KEY` environment variable.
2. The file `~/.config/garmin/connect-personal-api-key`.

Garmin's own [Python client](https://github.com/garmin/connect-personal-api-python) reads the
same places, so one setup works for both. Restrict the key file with `chmod 600`. Nimrag logs a
warning when group or other users can read it.

```elixir
{:ok, api_key} = Nimrag.Personal.Credentials.api_key()
client = Nimrag.Personal.Client.new(api_key: api_key)
```

### Fetching data

Every endpoint is a function in `Nimrag.Personal`. A call returns `{:ok, data, client}` or
`{:error, reason}`. Keep using the returned client: it carries the refreshed bearer token.

```elixir
{:ok, sleep, client} = Nimrag.Personal.daily_sleep(client, ~D[2026-11-20])
sleep.sleep_time_seconds

{:ok, steps, client} = Nimrag.Personal.daily_steps(client, ~D[2026-11-01], ~D[2026-11-20])
Enum.map(steps, &{&1.calendar_date, &1.total_steps})

{:ok, [activity | _], client} = Nimrag.Personal.search_activities(client, limit: 1)
{:ok, zip, client} = Nimrag.Personal.download_activity(client, activity.activity_id)
```

Positional arguments are the path parameters and the query parameters an endpoint needs.
Pass any other query parameter as an option, for example
`Nimrag.Personal.search_activities(client, start: 0, limit: 20, activity_type: "running")`.
An unknown option raises `ArgumentError`.

When Garmin has no data for the requested day, the response has status 204 and the typed
function returns `{:ok, nil, client}`. An error is one of three shapes:

- `{:error, %Req.Response{}}` for any other non-200 response.
- `{:error, %Nimrag.Error{reason: reason, client: client}}` for a failure in nimrag, with a
  `reason` of `{:rate_limited, retry_after_ms}`, `{:invalid_host, host}`,
  `{:token, reason}` (a 401 or 403 in it typically means a wrong or revoked API key),
  `{:invalid_response, error, body}` or `{:unexpected_body, body}`.
- `{:error, exception}` for a transport error, for example `Req.TransportError`.

After an error, the client with any token exchanged during the call is in the `client` field of
a `Nimrag.Error` and in `response.private.client` of a `Req.Response`.

### Caching the bearer token

To skip the token exchange on the next run, write the token to disk and read it back later:

```elixir
:ok = Nimrag.Personal.Credentials.write_token(client)

client = Nimrag.Personal.Client.new(api_key: api_key)
{:ok, token} = Nimrag.Personal.Credentials.read_token(client)
client = Nimrag.Personal.Client.put_token(client, token)
```

The cache lives in `~/.config/nimrag/personal_api_token.json` (or in `personal_api_token.json`
inside the `NIMRAG_CONFIG_PATH` directory when that env var is set) and is created with mode 0600.
It is tied to the API key and the Garmin domain, so a token issued for a different key is
rejected.

### Raw responses

Each function has a `_req` twin, for example `Nimrag.Personal.daily_sleep_req/3`. It returns
`{:ok, %Req.Response{}, client}` without decoding the body. If Garmin changes a response in a
way the generated structs don't handle yet, you can still read the raw body while waiting for a
fix.

### Data structure

- Every response struct lives in `Nimrag.Personal.Schemas`, under the name the spec gives it,
  for example `Nimrag.Personal.Schemas.DailySleepDTO`.
- Field names are the spec's camelCase keys in snake_case.
- Every field can be `nil`. Keys Garmin adds later are ignored, not rejected.
- `date` fields decode to `Date`, `date-time` fields to a UTC `DateTime` (ISO8601 with or
  without an offset, or epoch milliseconds), and `time` fields to `Time`.
- `date-time` fields whose key ends in `Local` (such as `sleepStartTimestampLocal`) are the
  user's wall-clock time without a zone, so they decode to a `NaiveDateTime`.

### Rate limit

Nimrag rate limits requests per API key, 60 requests every 30 seconds by default. It runs
its own limiter, built on [Hammer](https://github.com/ExHammer/hammer), so there's nothing to
set up. To change or disable the limit:

```elixir
Nimrag.Personal.Client.new(api_key: api_key, rate_limit: [scale_ms: 60_000, limit: 30])
Nimrag.Personal.Client.new(api_key: api_key, rate_limit: false)
```

## Contributing

```sh
$ mix deps.get
$ mix check
```

### Updating to a new Garmin spec

`Nimrag.Personal` and `Nimrag.Personal.Schemas` are generated. Don't edit them by hand.

```sh
# 1. Download the latest spec into priv/specs/personal/openapi.json
$ mix nimrag.spec.fetch personal
# 2. Regenerate lib/nimrag/personal.ex and lib/nimrag/personal/schemas/
$ mix nimrag.gen personal
# 3. Read the diff, run the tests, commit
$ mix check
```

The generator fails when the spec has an endpoint that has no function name yet. Add the
name to `priv/specs/personal/operations.exs` and generate again. When Garmin's spec
contradicts itself or what Garmin sends, record the fix in
`priv/specs/personal/overrides.exs` and explain it in a comment there. Keys Garmin sends but
the spec omits are added with a `{:merge, map}` override. The generator fails once the spec
declares one of those keys itself, so you can delete that override. `mix check` and CI run `mix nimrag.gen personal --check`, which fails when
the generated files are out of date.

The generator lives in `codegen/`. It is compiled only in the dev and test environments and
is not part of the Hex package.

## License

Copyright © 2026 Michal Forys

This project is licensed under the MIT license.

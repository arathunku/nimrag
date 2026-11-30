# Changelog

<!-- ### Bug fixes -->
<!-- ### Enhancements -->
<!-- ### Backwards incompatible changes -->

## 0.2.0 (2026-11-30)

### Backwards incompatible changes

- Nimrag now talks to Garmin's official
  [Personal API](https://developer.garmin.com/gc-developer-program/personal/personal-api)
  with a Personal API key. It no longer uses the unofficial connectapi.
- Removed the SSO login: `Nimrag.Auth`, `Nimrag.Client`, `Nimrag.Credentials`,
  `Nimrag.OAuth1Token` and `Nimrag.OAuth2Token`.
- Removed every `Nimrag.*` endpoint function and every `Nimrag.Api.*` struct. Endpoints that
  exist in the Personal API are in `Nimrag.Personal`. The others are gone.
- Removed the `config :nimrag, hammer: ...` setting. Nimrag starts its own rate limiter.

### Enhancements

- `Nimrag.Personal` covers all 28 Personal API endpoints. Each has a typed function and a
  `_req` twin.
- `Nimrag.Personal.Schemas` has a struct for each of the spec's 112 schemas.
- `Nimrag.Personal.Client`, `Nimrag.Personal.Auth` and `Nimrag.Personal.Credentials`:
  - The API key is exchanged for a bearer token, which is refreshed before it expires.
  - The key is found in `GARMIN_PERSONAL_API_KEY` or `~/.config/garmin/connect-personal-api-key`.
  - The token can be cached on disk.
- The client is generated from Garmin's spec. Run `mix nimrag.spec.fetch personal` and
  `mix nimrag.gen personal` to update it.
- Errors have three shapes: a non-2xx status is `{:error, %Req.Response{}}`, a transport error
  is `{:error, exception}`, and everything nimrag rejects (rate-limit denies, foreign hosts,
  failed token exchanges, response bodies that don't decode) is
  `{:error, %Nimrag.Error{reason: reason, client: client}}`, so callers can match on the reason.
- Updated Req to 0.7 and Hammer to 7.

## 0.1.0 (2024-03-29)

Init release

# Workshop Desk — wire contract

Every implementation (rails, sinatra, hanami, roda, road, loco, axum) must satisfy this
contract. Only this file, `seed.json`, `fixtures/` and the acceptance harness are shared.
No app imports code from another app or from `contract/`.

## Data

SQLite, UTC everywhere, ISO-8601 `YYYY-MM-DDTHH:MM:SSZ` on the wire.

| Table | Columns |
| --- | --- |
| users | id, email (unique), name, password_digest, role (`organizer`/`member`) |
| workshops | id, title, starts_at, capacity, canceled_at (nullable), poster (nullable path/key), created_at, updated_at — v2 adds `room` (nullable text) |
| bookings | id, workshop_id → workshops, user_id → users, created_at; unique (workshop_id, user_id) |
| confirmations | id, booking_id → bookings (unique), status (`pending`/`sent`/`failed`), attempts, last_error, sent_at |

Seeds come from `seed.json` with fixed IDs. Seeded passwords are `password` for all three
accounts (demo data only). `starts_at` values in the seed are relative offsets (`+7d`,
`-7d`) resolved against the reset time so "future" and "past" stay true.

Seeded workshops:

| id | title | capacity | state |
| --- | --- | --- | --- |
| 1 | 将棋入門ワークショップ | 1 | future, one seat |
| 2 | Tsume Shogi Clinic | 1 | future, full (booked by member 3) |
| 3 | Opening Theory Review | 10 | past |

## HTML

| Route | Who | Behaviour |
| --- | --- | --- |
| `GET /workshops?q=&page=` | anyone | list, 10 per page, title search (case-insensitive substring), empty state text `No workshops found`, each row shows remaining seats |
| `GET /workshops/:id` | anyone | detail, remaining seats, poster `<img>` if present, booking form for members |
| `GET /workshops/:id/poster` | anyone | poster bytes with correct content type, 404 if none |
| `GET /login`, `POST /login`, `POST /logout` | — | password login, session id rotated on login, logout clears session |
| `GET /workshops/new`, `POST /workshops` | organizer | create; fields `title`, `starts_at` (`YYYY-MM-DDTHH:MM`, UTC), `capacity`, `poster` |
| `GET /workshops/:id/edit`, `POST /workshops/:id` (or PATCH via `_method`) | organizer | update |
| `POST /workshops/:id/cancel` | organizer | sets canceled_at |
| `POST /workshops/:id/bookings` | member | book; success → 303 to `/bookings` |
| `GET /bookings` | signed in | "My Bookings" |
| `POST /bookings/:id/cancel` | owner of booking | cancel; others → 403 |

Validation (HTML: re-render with 422 and message; JSON: 422 `validation_failed`):
title 1–120 chars; starts_at parseable; capacity integer 1–500 and ≥ confirmed bookings;
poster PNG or JPEG by magic bytes, ≤ 2 MiB.

Booking rules, enforced inside one DB transaction: not canceled, not past, user not
already booked (unique index), bookings < capacity. Errors: `already_booked` (409),
`sold_out` (409), `not_bookable` (422).

All forms carry a CSRF token in a hidden field named `authenticity_token` *or* the
framework's own name — the harness scrapes the first `<input type="hidden">` whose name
contains `csrf` or `authenticity` or `_token`, and also reads `<meta name="csrf-token">`.
Unsigned-in writes to member/organizer routes → redirect to `/login` (HTML) or 401 (JSON).
Wrong role → 403.

## JSON

| Request | Response |
| --- | --- |
| `GET /api/workshops/:id` | 200 `{"id","title","starts_at","capacity","remaining"}` (+ `"room"` after v2), `ETag` header; `If-None-Match` match → 304 empty body |
| `POST /api/workshops/:id/bookings` | 201 `{"id": <booking id>}`; header `X-CSRF-Token` required |
| `DELETE /api/bookings/:id` | 204 empty |

Error body: `{"error": "<code>"}` with codes `unauthorized` 401, `forbidden` 403,
`not_found` 404, `already_booked`/`sold_out` 409, `not_bookable`/`validation_failed` 422,
`bad_request` 400 (malformed JSON or ids). Unknown `/api/*` route → 404 `not_found`.

## Live seats (WebSocket)

`GET /workshops/:id/live` upgrades to a WebSocket (RFC 6455). No sign-in is needed: seat
counts are public.

- On open, the server sends one text frame: `{"workshop_id": <id>, "remaining": <n>}`.
- Whenever the remaining count changes (a booking or a cancellation through HTML or the
  API, made by any process of the app), the server sends a frame with the new count
  within 2 s. Repeats of an unchanged count are allowed.
- An `Origin` header whose host differs from the request's `Host` is refused before the
  upgrade with a 4xx status (403 preferred): cross-site WebSocket hijacking protection.
  A request without `Origin` (a non-browser client) is allowed.
- An unknown workshop is refused before the upgrade with 404.
- A plain GET without the upgrade headers answers 4xx (400 or 426).
- The server answers a ping frame with a pong.

**Rails variant.** Rails uses its own WebSocket protocol, ActionCable, at `/cable`. The
channel is `SeatsChannel` with the param `workshop_id`, and its messages carry the same JSON.
An unknown workshop is a `reject_subscription`, and a cross-origin request is refused by
ActionCable's origin check (same host as the request, or `allowed_request_origins`).
ActionCable also refuses a request with no `Origin`, which is stricter than the rule above,
so the harness sends its own origin to `/cable`. The harness speaks both protocols
(`contract/acceptance/live_test.rb`).

## Operations

- `GET /up` → 200 `{"status":"ok"}` (liveness). `GET /ready` → 200 when the DB answers
  and migrations are current, 503 otherwise.
- Request log lines go to stdout; they must never contain passwords, cookies or CSRF tokens.
- Unhandled errors → 500 HTML page without stack traces in production.
- `GET /__test__/mail` (non-production only, or when `WORKSHOP_MAIL_SINK` is a directory the
  harness can read) — the mail sink is a directory of `*.eml` files; the harness reads
  `$MAIL_SINK_DIR/<app>/`.
- A worker process delivers `confirmations` outside the request. Env
  `WORKSHOP_FAIL_MAIL_ONCE=1` makes the first delivery attempt per confirmation raise, to
  prove retry. Each committed booking yields exactly one visible `.eml`.

## Environment variables (all apps)

`PORT`, `DATABASE_PATH`, `STORAGE_DIR`, `MAIL_SINK_DIR`, `SECRET_KEY_BASE`,
`APP_ENV` (`development`/`test`/`production`), `WORKSHOP_FIXTURE_LOGIN` (labelled
fixture-only fallback, must be refused when `APP_ENV=production`).

## Observable details the harness relies on

- `POST /workshops` success → 302/303 to `/workshops/:id`. Validation failure → 422.
- List and detail pages link each workshop as `href="/workshops/<id>"`.
- Detail page shows the text `Remaining seats: N`.
- `GET /bookings` shows each booking's workshop title and a cancel form whose action is
  `/bookings/<booking id>/cancel`.
- Missing or wrong CSRF token on a form or API write → 403 (422/400 accepted where that is
  the framework's built-in answer) and nothing is written.
- Upload over 2 MiB → 422 or 413. Not PNG/JPEG → 422.
- `POST /api/workshops/:id/bookings` with `Content-Type: application/json` and a body that
  is not valid JSON → 400 `bad_request`. An empty body is fine.
- Mail: one file per confirmation in `$MAIL_SINK_DIR/<app>/`, RFC 822 text with headers
  `To`, `Subject: Booking confirmed: <title>`, `X-Booking-Id: <id>`, and a
  `multipart/alternative` text + HTML body.
- `GET /__test__/boom` raises an unhandled exception when `APP_ENV` is not production, or
  when `WORKSHOP_TEST_ROUTES=1`. The response is 500 HTML with no backtrace or file paths
  in production mode.
- `POST /__test__/reset` is **not** provided over HTTP; each app has a reset command
  that recreates the DB, storage and mail sink from `seed.json`.

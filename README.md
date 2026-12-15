# Workshop Desk

One small booking app built eight times, to compare web stacks on the same work: seat limits, waitlists, sessions, live updates, background mail and migrations, all on SQLite.

| App | Stack |
| --- | --- |
| `road-native` | [Spin Road](https://github.com/rubyspins/spin-road) and [Spinoff](https://github.com/rubyspins/spinoff), compiled with Spinel |
| `road-rack` | The same source on CRuby and Puma |
| `roda`, `sinatra`, `hanami`, `rails` | Ruby on Puma |
| `axum`, `loco` | Rust |

We maintain Spin Road and Spinoff. If another app isn't written the way its community would write it, please open a pull request.

## Run one

You need Docker and Ruby 3.3 or later with the `minitest` gem.

```sh
bin/deploy-local --lifecycle roda     # build, start, then restart, upgrade and roll back
bin/acceptance --deployed roda        # the shared test suite
bin/down --deployed roda
```

Every app must pass the same [acceptance tests](contract/acceptance). The behaviour is described in [contract/spec.md](contract/spec.md).

## Benchmark

On Linux, with `wrk` installed, after deploying the apps:

```sh
bin/down --deployed
bench/real   # signed-in pages, bookings, logins and WebSockets
bench/run    # single endpoints
```

Results from 15 December 2026, median of two runs in opposite orders, with no failed requests:

| App | Mixed, per second | 99% within | JSON, per second | Memory, 500 WebSockets |
| --- | ---: | ---: | ---: | ---: |
| road-native | 8,500 | 7 ms | 13,795 | 17 MB |
| axum | 7,264 | 6 ms | 13,140 | 75 MB |
| road-rack | 3,620 | 12 ms | 5,066 | 92 MB |
| loco | 3,393 | 13 ms | 6,171 | 94 MB |
| roda | 1,350 | 43 ms | 2,796 | 87 MB |
| sinatra | 1,159 | 54 ms | 1,588 | 103 MB |
| hanami | 497 | 121 ms | 783 | 132 MB |
| rails | 404 | 230 ms | 944 | 225 MB |

*Mixed* is 32 connections from a signed-in member reading pages and JSON while another member books and cancels. Each app ran one web process with one request thread on a shared 2 vCPU server, with `wrk` on the same machine.

These are complete apps, not languages. What to know before quoting them:

- **Rust can go faster.** Most of Axum's time goes to SQLx and logging. With SQLite called directly and logging off, the same Axum endpoint served about 32,600 JSON requests per second. Road without logging served about 15,500.
- **One worker stops for a login.** While someone signed in repeatedly, road-native with one worker fell to 281 JSON requests per second. With two workers, the production default, it served over 8,000.
- **WebSocket designs differ.** Road reads the new seat count once and broadcasts it. Axum and Loco query once per socket, and Roda, Sinatra, Hanami and road-rack poll.

Spin Road and Spinoff are not on RubyGems yet, so `road/Gemfile` uses their Git tags.

MIT License.

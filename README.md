# Workshop Desk

One small booking app built eight times, to compare web stacks on the same work: seat limits, waitlists, sessions, live updates, background mail and migrations, all on SQLite.

| App | Stack |
| --- | --- |
| `road-native` | [Road](https://github.com/rubyspins/road) and [Spinoff](https://github.com/rubyspins/spinoff), compiled with Spinel |
| `road-rack` | The same source on CRuby and Puma |
| `roda`, `sinatra`, `hanami`, `rails` | Ruby on Puma |
| `axum`, `loco` | Rust |

We maintain Road and Spinoff. If another app isn't written the way its community would write it, please open a pull request.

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
bench/run
```

Each app gets one web process with one request thread. The results compare these complete apps, not languages in general: logging, queries, sessions and templates all differ.

## Status

Road and Spinoff are not on RubyGems yet, so `road/Gemfile` uses their Git tags. The two Road apps can't be built until `v0.6.0` and `v0.8.4` are tagged and `road/Gemfile.lock` is generated. The other six work today.

MIT License.

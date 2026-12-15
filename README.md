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
bench/run
```

Requests per second on 15 December 2026, median of four runs (two in each order):

| App | JSON | HTML list | Book and cancel | Memory |
| --- | ---: | ---: | ---: | ---: |
| road-native | 12,802 | 11,472 | 2,536 | 15 MB |
| axum | 11,515 | 2,448 | 1,825 | 13 MB |
| loco | 6,287 | 4,915 | 1,552 | 27 MB |
| road-rack | 4,923 | 3,886 | 2,413 | 97 MB |
| roda | 2,790 | 1,254 | 1,397 | 137 MB |
| sinatra | 1,741 | 1,088 | 1,108 | 116 MB |
| rails | 1,062 | 701 | 298 | 201 MB |
| hanami | 786 | 677 | 598 | 132 MB |

The machine was a shared 2 vCPU Skylake cloud server with Debian 13, with `wrk` on the same machine. Road was v0.6.0; v0.7.0 only renames the gem.

Compare the HTML column with care: for visitors who aren't signed in, Road skips a session write that other apps may make. JSON is the fairest comparison.

Each app gets one web process with one request thread. The results compare these complete apps, not languages in general: logging, queries, sessions and templates all differ.

Spin Road and Spinoff are not on RubyGems yet, so `road/Gemfile` uses their Git tags.

MIT License.

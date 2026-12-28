# The runtime targets: each command is the framework's own.
SPINEL_ROOT = ENV.fetch("SPINEL_ROOT", File.expand_path("../spinel", __dir__)) # road-native outside Docker only

Targets.define "road-rack", dir: "road",
  setup: "bundle install",
  test: "bundle exec road test",
  reset: "bundle exec ruby server.rb reset",
  web: "bundle exec puma -t 1:1 -w 2 -b tcp://127.0.0.1:$PORT config.ru",
  worker: "bundle exec ruby server.rb worker"

Targets.define "road-native", dir: "road",
  setup: "bundle install && bundle exec road build server.rb -o build/desk",
  test: "bundle exec road test",
  reset: "build/desk reset",
  web: "build/desk serve",
  worker: "build/desk worker",
  env: { "SPINEL_ROOT" => SPINEL_ROOT, "WORKERS" => "2", "BIND" => "127.0.0.1" }

Targets.define "roda", dir: "roda",
  setup: "bundle install",
  test: "bundle exec rake test",
  reset: "bundle exec rake reset",
  web: "bundle exec puma -t 1:1 -w 2 -b tcp://127.0.0.1:$PORT config.ru",
  worker: "bundle exec rake worker"

Targets.define "rails", dir: "rails",
  setup: "bundle install",
  test: "bin/rails test",
  reset: "bin/rails db:drop db:prepare",
  web: "bin/rails server -b 127.0.0.1 -p $PORT",
  worker: "bin/jobs",
  env: { "LOGIN_RATE_LIMIT" => "10000", "RAILS_LOG_TO_STDOUT" => "1" }

Targets.define "sinatra", dir: "sinatra",
  setup: "bundle install",
  test: "bundle exec rake test",
  reset: "bundle exec rake reset",
  web: "bundle exec puma -t 1:1 -w 2 -b tcp://127.0.0.1:$PORT config.ru",
  worker: "bundle exec rake worker"

# Hanami reads DATABASE_URL and HANAMI_ENV; the contract gives DATABASE_PATH and APP_ENV.
HANAMI_ENV_PREFIX = "HANAMI_ENV=$APP_ENV DATABASE_URL=sqlite://$DATABASE_PATH"
Targets.define "hanami", dir: "hanami",
  setup: "bundle install && npm install && #{HANAMI_ENV_PREFIX} bundle exec hanami assets compile",
  test: "HANAMI_ENV=test bundle exec hanami db prepare && bundle exec rspec",
  reset: "#{HANAMI_ENV_PREFIX} bundle exec hanami db drop && #{HANAMI_ENV_PREFIX} bundle exec hanami db prepare",
  web: "#{HANAMI_ENV_PREFIX} bundle exec hanami server --no-code-reloading --host 127.0.0.1 --port $PORT",
  worker: "#{HANAMI_ENV_PREFIX} bundle exec rake worker",
  env: { "HANAMI_WEB_CONCURRENCY" => "2", "HANAMI_MAX_THREADS" => "1" }

Targets.define "axum", dir: "axum",
  setup: "cargo build --release",
  test: "cargo test --release",
  reset: "target/release/desk reset",
  web: "target/release/desk serve",
  worker: "target/release/desk worker",
  env: { "BIND" => "127.0.0.1" }

# Loco reads its environment from `-e`, the contract's variables through config/<env>.yaml
# (get_env). Views are read from assets/views at runtime, so commands run in loco/.
LOCO = "target/release/desk-cli"
Targets.define "loco", dir: "loco",
  setup: "cargo build --release",
  test: "cargo test --release",
  reset: "rm -f \"$DATABASE_PATH\" \"$DATABASE_PATH\"-* && #{LOCO} db migrate -e $APP_ENV && #{LOCO} task reset -e $APP_ENV",
  web: "#{LOCO} start -e $APP_ENV",
  worker: "#{LOCO} start --worker -e $APP_ENV",
  env: { "BINDING" => "127.0.0.1", "LOG_LEVEL" => "info", "SEED_PATH" => "../contract/seed.json" }

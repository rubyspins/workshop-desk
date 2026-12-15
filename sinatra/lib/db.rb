require "sequel"

Sequel.default_timezone = :utc
Sequel.extension :migration

DB = Sequel.sqlite(ENV.fetch("DATABASE_PATH", "desk.sqlite3"), timeout: 5000)
DB.run "PRAGMA journal_mode = WAL"
DB.extension :pagination

Sequel::Model.plugin :timestamps, update_on_create: true
Sequel::Model.plugin :validation_helpers

MIGRATIONS = File.expand_path("../db/migrate", __dir__)

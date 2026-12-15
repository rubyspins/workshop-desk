# The database connection. Sequel keeps times in UTC; WAL and a busy timeout let the web
# workers and the mail worker share the file.
require "sequel"

Sequel.default_timezone = :utc
Sequel.extension :migration

DB = Sequel.sqlite(ENV.fetch("DATABASE_PATH", "desk.sqlite3"), timeout: 5000)
DB.run "PRAGMA journal_mode = WAL"
DB.run "PRAGMA foreign_keys = ON"
DB.extension :pagination

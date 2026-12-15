# frozen_string_literal: true

# Workshop Desk stores UTC: Sequel hands back Time values in UTC, and SQLite runs in WAL mode
# so the web processes and the worker can read while one of them writes.
Hanami.app.configure_provider :db do
  after :prepare do
    require "sequel"
    Sequel.default_timezone = :utc
  end

  after :start do
    target["db.gateway"].connection.run("PRAGMA journal_mode = WAL")
  end
end

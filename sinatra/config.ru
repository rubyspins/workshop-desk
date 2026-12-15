require_relative "app"
# Puma preloads and forks: each worker opens its own SQLite connection.
DB.disconnect
run DeskApp

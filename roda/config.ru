require_relative "app"
# Puma preloads the app and forks workers: drop the connection opened at boot so each
# worker opens its own (sqlite3 2.x refuses a handle inherited across fork).
DB.disconnect
run App.freeze.app

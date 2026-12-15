# The entry point on both runtimes. Natively, road-build compiles this file:
#
#   bundle exec road-build server.rb -o build/desk
#   build/desk migrate
#   PORT=4106 build/desk                             # serve; BIND defaults to 127.0.0.1
#   build/desk worker                                 # confirmation mail, beside the server
#
# On CRuby: bundle exec ruby server.rb migrate, then bundle exec puma config.ru, and
# bundle exec ruby server.rb worker.
require_relative "app"
require "road/server"
require "road/worker"
require "road/cli"
require "road/schema_status"

cli = Road::CLI.new("desk", revision: ENV.fetch("DESK_REVISION", "dev"))
cli.command("serve", "Serve HTTP until SIGTERM") do |_args|
  Road::Server.from_env(DeskApp.handler).run
  0
end
cli.command("migrate", "Back up, then apply pending migrations and create the sessions table") do |_args|
  backup = "#{Desk.path}.pre-migrate-#{Time.now.to_i}"
  version = Spinoff::Migrator.run(Desk.db, Spinoff.migrations, backup: backup)
  puts "desk: backup written to #{backup}" if File.exist?(backup)
  DeskApp::SESSIONS.install
  puts "desk: #{Desk.path} at schema version #{version}"
  0
end
cli.command("db status", "Compare the database schema with this build") do |_args|
  Road::SchemaStatus.report(Desk.path, Desk.latest_version)
end
cli.command("reset", "Recreate the database from the seed (demo data only)") do |_args|
  if Desk.production? && ENV["WORKSHOP_ALLOW_RESET"] != "1"
    puts "desk: reset refuses APP_ENV=production (set WORKSHOP_ALLOW_RESET=1 for a demo)"
    1
  else
    [Desk.path, "#{Desk.path}-wal", "#{Desk.path}-shm"].each { |f| File.delete(f) if File.exist?(f) }
    Desk.path = Desk.path
    Desk.migrate
    DeskApp::SESSIONS.install
    Seed.load(ENV.fetch("SEED_PATH", "../contract/seed.json"))
    puts "desk: #{Desk.path} reset from the seed"
    0
  end
end
# Road's jobs process stops on a flag its TERM trap sets; this app-owned loop does the
# same, so SIGTERM finishes the delivery in progress and exits 0 (natively too).
cli.command("worker", "Deliver confirmation mail until SIGTERM") do |_args|
  puts "desk worker: delivering to #{Desk.mail_dir}"
  STDOUT.flush
  Road::Worker.new("desk worker", interval: 0.5).run { Confirmations.deliver_pending > 0 }
end
cli.routes(DeskApp.router)
cli.require_env("DATABASE_PATH")
cli.check("database") { File.exist?(Desk.path) ? "" : "database file does not exist (run migrate)" }
cli.default("serve")
exit cli.run(ARGV)

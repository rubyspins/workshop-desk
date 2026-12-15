# The eight runtime targets and the framework-native commands the bin/ wrappers run.
# The wrappers print each command before running it.
module Targets
  ROOT = File.expand_path("../..", __dir__)

  Target = Struct.new(:name, :dir, :port, :setup, :test, :reset, :web, :worker, :env, keyword_init: true) do
    def path = File.join(ROOT, dir)
  end

  PORTS = File.read(File.join(ROOT, "bin/ports.env")).scan(/^(\w+)_PORT=(\d+)/).to_h { |k, v| [k.downcase.tr("_", "-"), v.to_i] }

  ALL = {}

  # First deploy of a fresh volume: demo data. Production refuses a reset unless
  # WORKSHOP_ALLOW_RESET=1; Rails and Hanami seed a new database as part of db:prepare.
  SEED = {
    "rails" => %w[./bin/rails db:prepare],
    "hanami" => %w[bundle exec hanami db prepare],
    "sinatra" => %w[bundle exec rake reset],
    "roda" => %w[bundle exec rake reset],
    "road-rack" => %w[bundle exec ruby server.rb reset],
    "road-native" => %w[desk reset],
    "axum" => %w[desk reset],
    "loco" => ["sh", "-c", "desk-cli db migrate -e production && desk-cli task reset -e production"]
  }


  def self.define(name, **opts)
    ALL[name] = Target.new(name: name, port: PORTS.fetch(name), env: {}, **opts)
  end

  def self.fetch(name) = ALL.fetch(name) { abort "unknown target #{name}; known: #{ALL.keys.join(", ")}" }

  def self.running(deployed: false)
    dir = File.join(ROOT, deployed ? "run/deployed" : "run")
    ALL.keys.select { |n| File.exist?(File.join(dir, "#{n}.web.pid")) || (deployed && File.exist?(File.join(dir, "#{n}.up"))) }
  end

  # Common environment for a target in development/acceptance mode.
  def self.env_for(t)
    run = File.join(ROOT, "run")
    {
      "PORT" => t.port.to_s,
      "LANG" => "en_US.UTF-8",
      "APP_ENV" => "development",
      "DATABASE_PATH" => File.join(run, "db", "#{t.name}.sqlite3"),
      "STORAGE_DIR" => File.join(run, "storage", t.name),
      "MAIL_SINK_DIR" => File.join(run, "mail", t.name),
      "SECRET_KEY_BASE" => "dev-only-" + ("0" * 64),
      "WORKSHOP_FAIL_MAIL_ONCE" => "1"
    }.merge(t.env)
  end
end

require_relative "../../targets"

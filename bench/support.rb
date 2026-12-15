# Shared by bench/run and bench/real: starts one production image on a freshly seeded
# database, reads its CPU and memory from cgroup v2, and runs wrk.
require "fileutils"
require "json"
require "net/http"
require_relative "../bin/lib/targets"
$LOAD_PATH.unshift(File.join(Targets::ROOT, "contract/acceptance"))
require "client"
Encoding.default_external = Encoding::UTF_8
$stdout.sync = true

ROOT = Targets::ROOT
OUT = File.join(ROOT, "run/bench")
PORT = Integer(ENV.fetch("BENCH_PORT", "4690"))
BASE = "http://127.0.0.1:#{PORT}"
NAME = "deskbench"
PUMA = %W[bundle exec puma -q -t 1:1 -w 0 -b tcp://127.0.0.1:#{PORT} config.ru]
WEB = Hash.new(PUMA).merge("road-native" => %w[desk serve], "axum" => %w[desk serve],
                           "loco" => %w[desk-cli start -e production])
ENVIRONMENT = {
  "PORT" => PORT, "BIND" => "127.0.0.1", "BINDING" => "127.0.0.1", "LANG" => "C.UTF-8",
  "WORKERS" => 1, "TOKIO_WORKER_THREADS" => 1, "WEB_CONCURRENCY" => 0, "RAILS_MAX_THREADS" => 1,
  "HANAMI_WEB_CONCURRENCY" => 0, "HANAMI_MAX_THREADS" => 1, "RUBY_YJIT_ENABLE" => 1,
  "LOGIN_RATE_LIMIT" => 1_000_000, "WORKSHOP_FAIL_MAIL_ONCE" => 0
}

def median(values) = values.sort.then { |v| (v[(v.size - 1) / 2] + v[v.size / 2]) / 2.0 }

def get(path, headers = {})
  Net::HTTP.start("127.0.0.1", PORT, open_timeout: 1, read_timeout: 5) { |h| h.get(path, headers) }
rescue SystemCallError, IOError, Timeout::Error
  nil
end

# Apps log every request as they do in production, but to nothing: with Docker's default log
# driver, collecting the lines takes a core's worth of work and caps the fastest apps.
def docker(name, dir, *options, command, env: {})
  system("docker", "run", *options, "--log-driver", "none", "--network", "host", "-v", "#{dir}:/data", "-v", "#{dir}/mail:/mail",
         "--env-file", File.join(ROOT, "run/deployed/secrets.env"),
         *ENVIRONMENT.merge(env).flat_map { |k, v| ["-e", "#{k}=#{v}"] },
         "workshops/#{name}:current", *command, out: File.join(dir, "docker.log"), err: %i[child out], exception: true)
end

# CPU seconds so far and resident memory of every process in the container.
def usage(pid)
  group = "/sys/fs/cgroup" + File.read("/proc/#{pid}/cgroup").strip.split(":", 3).last
  rss = File.readlines("#{group}/cgroup.procs").sum { |p| File.read("/proc/#{p.strip}/status")[/VmRSS:\s+(\d+)/, 1].to_i }
  [File.read("#{group}/cpu.stat")[/usage_usec (\d+)/, 1].to_i / 1e6, rss / 1024.0]
end

def wrk(seconds, args, env) = IO.popen(env, ["wrk", "-d#{seconds}s", "--latency", *args], err: %i[child out], &:read)

def ms(value) = value.to_f * {"us" => 0.001, "ms" => 1, "s" => 1000}.fetch(value[/[a-z]+/])

# Starts the app on fresh data and returns its process id.
def start(name, env = {})
  dir = File.join(OUT, "data", name)
  FileUtils.rm_rf(dir)
  FileUtils.mkdir_p(File.join(dir, "mail"))
  FileUtils.chown_R(1000, 1000, dir) # the images' user
  docker(name, dir, "--rm", "-e", "WORKSHOP_ALLOW_RESET=1", Targets::SEED.fetch(name))
  docker(name, dir, "--rm", "-d", "--name", NAME, WEB[name], env: env)
  pid = `docker inspect --format '{{.State.Pid}}' #{NAME}`.to_i
  200.times { get("/ready")&.code == "200" ? break : sleep(0.1) }
  abort "#{name}: not ready" unless get("/ready")&.code == "200"
  pid
end

def stop = system("docker", "stop", NAME, out: File::NULL, err: File::NULL)

# Requests per second, median and 99th percentile latency, and failed requests.
def parse(log)
  errors = log[/Non-2xx or 3xx responses: (\d+)/, 1].to_i + log[/Socket errors: .*/].to_s.scan(/\d+/).sum(&:to_i) + log[/other=(\d+)/, 1].to_i
  {rps: log[/Requests\/sec:\s+([\d.]+)/, 1].to_f.round, p50_ms: ms(log[/^\s+50%\s+(\S+)/, 1]).round(2),
   p99_ms: ms(log[/^\s+99%\s+(\S+)/, 1]).round(2), errors: errors}
end

def machine
  cpu = File.read("/proc/cpuinfo")[/model name\s*:\s*(.*)/, 1]
  os = File.read("/etc/os-release")[/PRETTY_NAME="(.*)"/, 1]
  "#{cpu}, #{`nproc`.strip} vCPU, #{os}, wrk #{`wrk -v 2>&1`[/wrk (\S+)/, 1]}"
end

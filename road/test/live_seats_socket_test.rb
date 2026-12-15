# Live seats over real sockets under Puma (CRuby only: threads, fork and Puma do not
# compile natively, where every socket runs on the server's one thread). bin/check runs it
# after test/app_test.rb.
#
# Puma runs each hijacked WebSocket on a thread of its own beside the request thread. Here
# a thread stands in for a request that has booked a seat and not committed yet, while the
# sockets' ticks read the count: they must only ever send committed counts.
#
#   bundle exec ruby test/live_seats_socket_test.rb
ENV["MAIL_SINK_DIR"] = "build/mail"
ENV["STORAGE_DIR"] = "build/storage"
ENV["LIVE_SEATS_TICK"] = "0.2" # five ticks a second: each window below spans three or more
TICK = 0.2
require_relative "../app"
require "puma"
require "puma/server"
require_relative "../../contract/acceptance/ws"

$failures = 0

def check(label, actual, expected)
  ok = actual == expected
  $failures += 1 unless ok
  puts "#{ok ? "ok  " : "FAIL"} #{label}: #{actual.inspect}#{ok ? "" : " (expected #{expected.inspect})"}"
end

path = ENV.fetch("DESK_SOCKET_TEST_DB", "build/socket-test.sqlite3")
Dir.mkdir("build") unless Dir.exist?("build")
[path, "#{path}-wal", "#{path}-shm"].each { |f| File.delete(f) if File.exist?(f) }
Desk.path = path
Desk.migrate
DeskApp::SESSIONS.install
Seed.load(ENV.fetch("SEED_PATH", "../contract/seed.json"))
WORKSHOP = 1 # capacity 1, nothing booked: remaining 1

server = Puma::Server.new(DeskApp, nil, {min_threads: 1, max_threads: 1})
port = server.add_tcp_listener("127.0.0.1", 0).addr[1]
server.run
base = "http://127.0.0.1:#{port}"

def open_live(base)
  hs = Acceptance::WS.open(base, "/workshops/#{WORKSHOP}/live")
  raise "upgrade refused: #{hs.status}" unless hs.ws
  hs.ws
end

# Every remaining count each socket is sent within seconds.
def counts(sockets, seconds)
  seen = sockets.map { [] }
  deadline = Time.now + seconds
  while (left = deadline - Time.now) > 0
    sockets.each_with_index do |ws, i|
      text = ws.read_text(timeout: [left, TICK / 2].min)
      seen[i] << JSON.parse(text)["remaining"] if text
    end
  end
  seen
end

# The first count after deadline seconds equal to want, or the last seen.
def await(ws, want, seconds = 3)
  last = nil
  deadline = Time.now + seconds
  while Time.now < deadline
    text = ws.read_text(timeout: 0.3) or next
    last = JSON.parse(text)["remaining"]
    return last if last == want
  end
  last
end

# A request thread with an uncommitted booking, held open until the gate opens.
def hold_booking(commit:)
  ready = Queue.new
  gate = Queue.new
  thread = Thread.new do
    Desk.db.transaction(rollback: !commit) do
      Desk.db[:bookings].insert(workshop_id: WORKSHOP, user_id: 2, created_at: Desk.stamp)
      Desk.db[:confirmations].insert(booking_id: Desk.db.last_insert_id, status: "pending", attempts: 0, created_at: Desk.stamp)
      ready << true
      gate.pop
    end
  end
  ready.pop
  [thread, gate]
end

a = open_live(base)
b = open_live(base)
check "both sockets get the snapshot", [a.read_text, b.read_text].map { |t| JSON.parse(t)["remaining"] }, [1, 1]
opened = LiveReader.opened

thread, gate = hold_booking(commit: false)
seen = counts([a, b], TICK * 4) # several ticks while the booking is in flight
gate << true
thread.join
check "no socket sees an uncommitted booking", seen.flatten.include?(0), false
check "nor after its rollback", counts([a, b], TICK * 3).flatten.include?(0), false

thread, gate = hold_booking(commit: true)
seen = counts([a, b], TICK * 4)
check "nor while the next one is in flight", seen.flatten.include?(0), false
gate << true
thread.join
check "the committed booking reaches both sockets", [await(a, 0), await(b, 0)], [0, 0]
check "one reader connection for every tick", LiveReader.opened, opened

b.close
c = open_live(base)
check "a reconnected socket gets the committed count", JSON.parse(c.read_text)["remaining"], 0

# A reader error skips a tick; the socket stays open and the next tick reads again.
original = LiveReader.method(:snapshot_remaining)
LiveReader.define_singleton_method(:snapshot_remaining) { |_id| raise Spinoff::SQLiteError, "disk I/O error" }
booking = Desk.db[:bookings].where(workshop_id: WORKSHOP).get(:id)
Bookings.cancel(booking)
sleep TICK * 3 # ticks that fail
LiveReader.define_singleton_method(:snapshot_remaining, original)
check "after a reader error the socket recovers", [await(a, 1), await(c, 1)], [1, 1]

# A forked child opens its own reader; the parent's is untouched.
reader, writer = IO.pipe
pid = fork do
  reader.close
  writer.write([LiveSeats.message(WORKSHOP), LiveReader.opened].inspect)
  writer.close
  exit!(0)
end
writer.close
child = reader.read
Process.wait(pid)
check "a forked child reads on a connection of its own",
      child, [LiveSeats.message(WORKSHOP), LiveReader.opened + 1].inspect

[a, c].each(&:close)
server.stop(true)
LiveReader.close
check "the reader closes at shutdown", LiveReader.instance_variable_get(:@db), nil

puts $failures == 0 ? "all checks pass" : "#{$failures} checks failed"
exit($failures == 0 ? 0 : 1)

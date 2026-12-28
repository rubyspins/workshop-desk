# Workshop Desk's own test: runs on CRuby and as a native binary, against a throwaway
# database (road test runs both). Domain rules first, then the app through Road's
# in-process test client.
#
#   bundle exec ruby test/app_test.rb
#   bundle exec road-build test/app_test.rb -o build/app_test && build/app_test
ENV["MAIL_SINK_DIR"] = "build/mail"
ENV["STORAGE_DIR"] = "build/storage"
require_relative "../app"
require "road/testing"

$failures = 0

def check(label, actual, expected)
  ok = actual == expected
  $failures += 1 unless ok
  puts "#{ok ? "ok  " : "FAIL"} #{label}: #{actual}#{" (expected #{expected})" unless ok}"
end

# The app is loaded already: DeskApp::SESSIONS resolves its path on first use (Road #7).
path = ENV.fetch("DESK_TEST_DB", "build/test.sqlite3")
Dir.mkdir("build") unless Dir.exist?("build")
[path, "#{path}-wal", "#{path}-shm"].each { |f| File.delete(f) if File.exist?(f) }
Desk.path = path
check "migrate to the latest version", Desk.migrate, Desk.latest_version
check "every migration file is in db/migrations.rb", Spinoff::Migrator.missing("db/migrations").length, 0
DeskApp::SESSIONS.install
Seed.load(ENV.fetch("SEED_PATH", "../contract/seed.json"))

# Domain
check "password verifies", Passwords.verify("password", Users.find(2)["password_digest"]), true
check "wrong password fails", Passwords.verify("nope", Users.find(2)["password_digest"]), false
check "authenticate trims and downcases email", Users.authenticate(" MEI@example.test ", "password")["id"], 2
check "sessions use the test database", DeskApp::SESSIONS.path, path
check "seeded digests are Road::Password's", Users.find(2)["password_digest"].start_with?("$pbkdf2-sha256$i=600000$"), true
# An account from before Road::Password: Desk's own format for "password".
legacy = "pbkdf2-sha256$120000$00112233445566778899aabbccddeeff$" \
         "#{OpenSSL::KDF.pbkdf2_hmac("password", salt: "00112233445566778899aabbccddeeff", iterations: 120_000, length: 32,
           hash: "SHA256").unpack1("H*")}"
Desk.db[:users].where(id: 3).update(password_digest: legacy)
check "a legacy digest refuses a wrong password", Users.authenticate(Users.find(3)["email"], "nope"), nil
check "and stays as it was", Users.find(3)["password_digest"], legacy
check "a legacy digest signs in", Users.authenticate(Users.find(3)["email"], "password")["id"], 3
check "and is replaced by Road::Password's", Users.find(3)["password_digest"].start_with?("$pbkdf2-sha256$i=600000$"), true
check "which signs in next time", Users.authenticate(Users.find(3)["email"], "password")["id"], 3
check "png magic", Workshops.poster_extension("\x89PNG\r\n\x1A\nrest".b), "png"
check "jpeg magic", Workshops.poster_extension("\xFF\xD8\xFF\xE0".b), "jpg"
check "text is not an image", Workshops.poster_extension("hello"), nil
_, errors = Workshops.validate({ "title" => "", "starts_at" => "soon", "capacity" => "0" }, nil, 0)
check "three validation errors", errors.length, 3
_, errors = Workshops.validate({ "title" => "ok", "starts_at" => "2030-01-01T10:00", "capacity" => "2" }, nil, 3)
check "capacity below booked", errors, ["Capacity cannot be below the 3 seats already booked"]
attrs, errors = Workshops.validate({ "title" => " Kifu ", "starts_at" => "2030-01-01T10:00", "capacity" => "2" }, nil, 0)
check "valid attributes", [attrs["title"], attrs["starts_at"], attrs["capacity"], errors.length],
  ["Kifu", "2030-01-01 10:00:00.000000", 2, 0]

def refusal(workshop_id, user_id)
  Bookings.book(workshop_id, user_id)
  "booked"
rescue Bookings::Refused => e
  "#{e.status} #{e.code}"
end

check "seeded full workshop", refusal(2, 2), "409 sold_out"
check "seeded past workshop", refusal(3, 2), "422 not_bookable"
check "unknown workshop", refusal(99, 2), "404 not_found"
booking = Bookings.book(1, 2)
check "book the last seat", Workshops.remaining(Workshops.find(1)), 0
check "the same member again", refusal(1, 2), "409 already_booked"
check "another member", refusal(1, 3), "409 sold_out"
check "outbox row commits with the booking", Desk.db[:confirmations].where(booking_id: booking).get(:status), "pending"
ENV["WORKSHOP_FAIL_MAIL_ONCE"] = "1"
Confirmations.deliver_pending
check "first attempt fails and stays pending", Desk.db[:confirmations].where(booking_id: booking).get(:status), "pending"
Confirmations.deliver_pending
check "retry sends", Desk.db[:confirmations].where(booking_id: booking).get(:status), "sent"
mail = File.read("#{Desk.mail_dir}/confirmation-#{Desk.db[:confirmations].where(booking_id: booking).get(:id)}.eml")
check "mail names the booking", mail.include?("X-Booking-Id: #{booking}\r\n"), true
Bookings.cancel(booking)
check "cancel frees the seat", Workshops.remaining(Workshops.find(1)), 1
check "origin host drops scheme and port", Desk.origin_host("http://Example.test:4106"), "example.test"
check "origin host of a bare host", Desk.origin_host("https://desk.example/path"), "desk.example"
check "live message", LiveSeats.message(1), "{\"workshop_id\":1,\"remaining\":1}"
# Live seats read committed rows only, on their own connection (a socket's tick under Puma
# runs beside a request that may be mid-transaction on Desk.db).
opened = LiveReader.opened
Desk.db.transaction(rollback: true) do
  Desk.db[:bookings].insert(workshop_id: 1, user_id: 2, created_at: Desk.stamp)
  check "Desk.db sees its own uncommitted booking", Workshops.remaining(Workshops.find(1)), 0
  check "live seats do not", LiveSeats.message(1), "{\"workshop_id\":1,\"remaining\":1}"
end
check "after the rollback", LiveSeats.message(1), "{\"workshop_id\":1,\"remaining\":1}"
live_booking = Bookings.book(1, 2)
check "a committed booking is live", LiveSeats.message(1), "{\"workshop_id\":1,\"remaining\":0}"
Bookings.cancel(live_booking)
check "and its cancellation", LiveSeats.message(1), "{\"workshop_id\":1,\"remaining\":1}"
check "an unknown workshop has no seats", LiveSeats.message(99), "{\"workshop_id\":99,\"remaining\":0}"
check "one reader connection for every read", LiveReader.opened, opened
refused = begin
  LiveReader.connection.write("DELETE FROM bookings", [])
  "written"
rescue Spinoff::SQLiteError
  "refused"
end
check "the reader cannot write", refused, "refused"
LiveReader.close
check "a closed reader reopens", [LiveSeats.message(1), LiveReader.opened], ["{\"workshop_id\":1,\"remaining\":1}", opened + 1]

# HTTP, in process
client = Road::Testing::Client.new(DeskApp)

# What a browser sends back: every cookie the response set and did not delete.
def cookie_of(response) = response.header_values("set-cookie").reject { |c| c.include?("Max-Age=0") }.map { |c| c.split(";").first }.join("; ")

def sid_of(cookie) = cookie[/(?:\A|; )road\.sid=([^;]+)/, 1].to_s

def token_of(body) = body[/name="_csrf" value="([^"]+)"/, 1].to_s

check "up", client.get("/up").body, '{"status":"ok"}'.b
check "ready", client.get("/ready").status, 200
check "list", client.get("/workshops").body.include?("Tsume Shogi Clinic"), true
check "search empty state", client.get("/workshops?q=zzz").body.include?("No workshops found"), true
check "unknown page", client.get("/nowhere").status, 404
check "api 404 is JSON", client.get("/api/workshops/99").body, '{"error":"not_found"}'.b

api = client.get("/api/workshops/1")
check "api fields", JSON.parse(api.body).keys, %w[id title starts_at capacity remaining room]
tag = api.header("etag").to_s
check "etag present", tag.start_with?("\""), true
check "if-none-match gives 304", client.request("GET", "/api/workshops/1", headers: { "If-None-Match" => tag }).status, 304

login_page = client.get("/login")
cookie = cookie_of(login_page)
token = token_of(login_page.body)
check "the signed-out login form stores no session", sid_of(cookie), ""
check "its CSRF token rides in its own cookie", cookie.start_with?("road.sid.csrf="), true
form = { "Content-Type" => "application/x-www-form-urlencoded", "Cookie" => cookie }
check "login without token is refused", client.request("POST", "/login", headers: form, body: "email=mei%40example.test&password=password").status,
  403
signed = client.request("POST", "/login", headers: form, body: "_csrf=#{token}&email=mei%40example.test&password=password")
check "login redirects", signed.status, 303
member = cookie_of(signed)
check "login starts a stored session", sid_of(member).length, 43
page = client.request("GET", "/workshops/1", headers: { "Cookie" => member })
member_token = token_of(page.body)
check "member sees the booking form", page.body.include?("Book a seat"), true
json = { "Cookie" => member, "Content-Type" => "application/json", "X-CSRF-Token" => member_token }
created = client.request("POST", "/api/workshops/1/bookings", headers: json, body: "")
check "api booking", created.status, 201
check "api duplicate", client.request("POST", "/api/workshops/1/bookings", headers: json, body: "").body, '{"error":"already_booked"}'.b
check "api malformed json", client.request("POST", "/api/workshops/1/bookings", headers: json, body: "{x").status, 400
check "stranger gets 401", client.request("POST", "/api/workshops/1/bookings", headers: { "Content-Type" => "application/json" }, body: "").status,
  401
check "member cannot open the organizer form", client.request("GET", "/workshops/new", headers: { "Cookie" => member }).status, 403
booking_id = JSON.parse(created.body)["id"]
check "api cancel", client.request("DELETE", "/api/bookings/#{booking_id}", headers: json).status, 204

puts $failures == 0 ? "all checks pass" : "#{$failures} checks failed"
exit($failures == 0 ? 0 : 1)

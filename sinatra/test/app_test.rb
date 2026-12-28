ENV["APP_ENV"] = "test"
ENV["DATABASE_PATH"] = File.expand_path("../tmp/test.sqlite3", __dir__)
ENV["MAIL_SINK_DIR"] = File.expand_path("../tmp/test-mail", __dir__)
ENV["SECRET_KEY_BASE"] ||= "t" * 64
require "fileutils"
FileUtils.mkdir_p(File.expand_path("../tmp", __dir__))
Dir[ENV["DATABASE_PATH"] + "*"].each { |f| File.delete(f) }
FileUtils.rm_rf(ENV["MAIL_SINK_DIR"])

require_relative "../lib/db"
Sequel::Migrator.run(DB, MIGRATIONS)
require "minitest/autorun"
require "rack/test"
require_relative "../app"
require_relative "../lib/mailer"

DB.transaction do
  password = BCrypt::Password.create("password")
  DB[:users].multi_insert([{ id: 1, email: "organizer@example.test", name: "Oda", role: "organizer", password_digest: password },
                           { id: 2, email: "mei@example.test", name: "Mei", role: "member", password_digest: password },
                           { id: 3, email: "ken@example.test", name: "Ken", role: "member", password_digest: password }])
  now = Time.now.utc
  DB[:workshops].multi_insert([{ id: 1, title: "将棋入門ワークショップ", starts_at: now + 7 * 86_400, capacity: 1, created_at: now, updated_at: now },
                               { id: 2, title: "Tsume Shogi Clinic", starts_at: now + 14 * 86_400, capacity: 1, created_at: now, updated_at: now },
                               { id: 3, title: "Opening Theory Review", starts_at: now - 7 * 86_400, capacity: 10, created_at: now,
updated_at: now }])
  DB[:bookings].insert(id: 1, workshop_id: 2, user_id: 3, created_at: now)
end

module Rollback
  def run(*)
    (result = nil
     DB.transaction(rollback: :always, auto_savepoint: true) { result = super }
     result)
  end
end

class ModelTest < Minitest::Test
  include Rollback

  def refusal(workshop_id, user_id)
    Booking.book!(workshop_id, User[user_id])
    "booked"
  rescue Booking::Refused => e
    "#{e.status} #{e.code}"
  end

  def test_booking_rules
    assert_equal "409 sold_out", refusal(2, 2)
    assert_equal "422 not_bookable", refusal(3, 2)
    assert_equal "booked", refusal(1, 2)
    assert_equal "409 already_booked", refusal(1, 2)
    assert_equal "409 sold_out", refusal(1, 3)
  end

  def test_validation_messages
    workshop = Workshop.new.assign("title" => "", "starts_at" => "soon", "capacity" => "0")
    refute workshop.valid?
    assert_equal %i[title starts_at capacity].sort, workshop.errors.keys.sort
  end

  def test_outbox_retry_and_single_mail
    ENV["WORKSHOP_FAIL_MAIL_ONCE"] = "1"
    booking = Booking.book!(1, User[2])
    Mailer.deliver_pending
    assert_equal "pending", booking.confirmation.refresh.status
    Mailer.deliver_pending
    assert_equal "sent", booking.confirmation.refresh.status
    assert_equal 1, Dir[File.join(Desk.mail_dir, "*.eml")].count { |f| File.read(f).include?("X-Booking-Id: #{booking.id}\r\n") }
  ensure
    ENV.delete("WORKSHOP_FAIL_MAIL_ONCE")
  end
end

class HttpTest < Minitest::Test
  include Rollback
  include Rack::Test::Methods

  def app = DeskApp
  def token = last_response.body[/name="csrf-token" content="([^"]+)"/, 1]

  def sign_in(email)
    get "/login"
    post "/login", "authenticity_token" => token, "email" => email, "password" => "password"
    assert_equal 303, last_response.status
  end

  def test_list_search_and_empty_state
    get "/workshops"
    assert_includes last_response.body, "将棋入門ワークショップ"
    get "/workshops", "q" => "zzz"
    assert_includes last_response.body, "No workshops found"
  end

  def test_api_etag_and_404
    get "/api/workshops/1"
    assert_equal %w[id title starts_at capacity remaining room], JSON.parse(last_response.body).keys
    header "If-None-Match", last_response["ETag"]
    get "/api/workshops/1"
    assert_equal 304, last_response.status
    get "/api/nope"
    assert_equal({ "error" => "not_found" }, JSON.parse(last_response.body))
  end

  def test_csrf_and_api_flow
    post "/login", "email" => "mei@example.test", "password" => "password"
    assert_equal 403, last_response.status
    post "/api/workshops/1/bookings"
    assert_equal 401, last_response.status
    sign_in("mei@example.test")
    get "/workshops/1"
    header "X-CSRF-Token", token
    header "Content-Type", "application/json"
    post "/api/workshops/1/bookings", "{x"
    assert_equal 400, last_response.status
    post "/api/workshops/1/bookings", ""
    assert_equal 201, last_response.status
    delete "/api/bookings/#{JSON.parse(last_response.body)["id"]}"
    assert_equal 204, last_response.status
  end

  def test_live_origin_rule
    assert LiveSeats.allowed_origin?(nil, "example.test")
    assert LiveSeats.allowed_origin?("http://example.test:4102", "example.test")
    refute LiveSeats.allowed_origin?("http://evil.example", "example.test")
  end

  def test_live_refuses_plain_get_cross_origin_and_unknown
    get "/workshops/1/live"
    assert_equal 400, last_response.status
    get "/workshops/1/live", {}, "HTTP_ORIGIN" => "http://evil.example"
    assert_equal 403, last_response.status
    get "/workshops/999/live"
    assert_equal 404, last_response.status
  end

  def test_member_cannot_administer
    sign_in("mei@example.test")
    get "/workshops/new"
    assert_equal 403, last_response.status
  end
end

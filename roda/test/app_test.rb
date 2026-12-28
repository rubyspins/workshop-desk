ENV["APP_ENV"] = "test"
ENV["DATABASE_PATH"] = File.expand_path("../tmp/test.sqlite3", __dir__)
ENV["MAIL_SINK_DIR"] = File.expand_path("../tmp/test-mail", __dir__)
ENV["STORAGE_DIR"] = File.expand_path("../tmp/test-storage", __dir__)
ENV["SECRET_KEY_BASE"] ||= "t" * 64
require "fileutils"
FileUtils.mkdir_p(File.expand_path("../tmp", __dir__))
Dir[ENV["DATABASE_PATH"] + "*"].each { |f| File.delete(f) }
FileUtils.rm_rf(ENV["MAIL_SINK_DIR"])

require "minitest/autorun"
require "rack/test"
require_relative "../app"
Desk.migrate
Seed.load(File.expand_path("../../contract/seed.json", __dir__))

class DomainTest < Minitest::Test
  def run(*)
    (r = nil
     DB.transaction(rollback: :always, auto_savepoint: true) { r = super }
     r)
  end

  def refusal(workshop_id, user_id)
    Bookings.book(workshop_id, user_id)
    "booked"
  rescue Bookings::Refused => e
    "#{e.status} #{e.code}"
  end

  def test_booking_rules
    assert_equal "409 sold_out", refusal(2, 2)
    assert_equal "422 not_bookable", refusal(3, 2)
    assert_equal "404 not_found", refusal(99, 2)
    assert_equal "booked", refusal(1, 2)
    assert_equal "409 already_booked", refusal(1, 2)
    assert_equal "409 sold_out", refusal(1, 3)
    assert_equal 0, Workshops.remaining(Workshops.find(1))
  end

  def test_validation
    _, errors = Workshops.validate({ "title" => "", "starts_at" => "soon", "capacity" => "0" }, nil, 0)
    assert_equal 3, errors.size
    _, errors = Workshops.validate({ "title" => "ok", "starts_at" => "2030-01-01T10:00", "capacity" => "2" }, nil, 3)
    assert_equal ["Capacity cannot be below the 3 seats already booked"], errors
  end

  def test_poster_magic
    assert_equal "png", Workshops.poster_extension("\x89PNG\r\n\x1A\nxx".b)
    assert_equal "jpg", Workshops.poster_extension("\xFF\xD8\xFF\xE0".b)
    assert_nil Workshops.poster_extension("hello")
  end

  def test_outbox_retry
    ENV["WORKSHOP_FAIL_MAIL_ONCE"] = "1"
    booking = Bookings.book(1, 2)
    Confirmations.deliver_pending
    assert_equal "pending", DB[:confirmations].where(booking_id: booking).get(:status)
    Confirmations.deliver_pending
    assert_equal "sent", DB[:confirmations].where(booking_id: booking).get(:status)
    assert_equal 1, Dir[File.join(Desk.mail_dir, "*.eml")].count { |f| File.read(f).include?("X-Booking-Id: #{booking}\r\n") }
  ensure
    ENV.delete("WORKSHOP_FAIL_MAIL_ONCE")
  end
end

class HttpTest < Minitest::Test
  include Rack::Test::Methods

  def app = App.app

  def run(*)
    (r = nil
     DB.transaction(rollback: :always, auto_savepoint: true) { r = super }
     r)
  end

  def token = last_response.body[/name="_csrf" value="([^"]+)"/, 1]

  def sign_in(email)
    get "/login"
    post "/login", "_csrf" => token, "email" => email, "password" => "password"
    assert_equal 303, last_response.status
  end

  def test_list_and_search
    get "/workshops"
    assert_includes last_response.body, "将棋入門ワークショップ"
    get "/workshops", "q" => "zzz"
    assert_includes last_response.body, "No workshops found"
  end

  def test_api_etag
    get "/api/workshops/1"
    assert_equal %w[id title starts_at capacity remaining room], JSON.parse(last_response.body).keys
    header "If-None-Match", last_response["ETag"]
    get "/api/workshops/1"
    assert_equal 304, last_response.status
  end

  def test_login_needs_csrf
    post "/login", "email" => "mei@example.test", "password" => "password"
    assert_equal 403, last_response.status
  end

  def test_api_booking_flow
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
    id = JSON.parse(last_response.body)["id"]
    post "/api/workshops/1/bookings", ""
    assert_equal({ "error" => "already_booked" }, JSON.parse(last_response.body))
    delete "/api/bookings/#{id}"
    assert_equal 204, last_response.status
  end

  def test_live_origin_rule
    assert LiveSeats.allowed_origin?(nil, "example.test")
    assert LiveSeats.allowed_origin?("http://example.test:4104", "example.test")
    refute LiveSeats.allowed_origin?("http://evil.example", "example.test")
    refute LiveSeats.allowed_origin?("not a uri", "example.test")
  end

  def test_live_refuses_plain_get_and_cross_origin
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

# Shared setup for the acceptance suite. Configure with environment variables:
#
#   TARGET_URL     base URL of the running app (required), e.g. http://127.0.0.1:4104
#   APP            app name, used for the mail sink subdirectory (required)
#   MAIL_SINK_DIR  root of the mail sinks (default: ../../run/mail)
#   APP_LOG        file with the app's request log, checked for leaked secrets (optional)
#   DEPLOYED=1     the app runs in production mode (no /__test__ routes unless enabled)
require "minitest/autorun"
require "fileutils"
require "time"
require_relative "client"

module Acceptance
  ROOT = File.expand_path("../..", __dir__)
  FIXTURES = File.join(ROOT, "contract", "fixtures")
  BASE = ENV.fetch("TARGET_URL")
  APP = ENV.fetch("APP")
  MAIL_DIR = File.join(ENV.fetch("MAIL_SINK_DIR", File.join(ROOT, "run", "mail")), APP)
  DEPLOYED = ENV["DEPLOYED"] == "1"

  ORGANIZER = "organizer@example.test"
  MEI = "mei@example.test"
  KEN = "ken@example.test"

  module Helpers
    def client = Client.new(BASE)

    def signed_in(email)
      c = client
      r = c.sign_in(email)
      assert_includes [302, 303], r.status, "login as #{email} → #{r.status}: #{r.body[0, 300]}"
      c
    end

    def organizer = @organizer ||= signed_in(ORGANIZER)
    def mei = @mei ||= signed_in(MEI)
    def ken = @ken ||= signed_in(KEN)

    def fixture(name) = File.binread(File.join(FIXTURES, name))

    def future(days = 10) = (Time.now.utc + days * 86_400).strftime("%Y-%m-%dT%H:%M")

    def unique(prefix = "WS") = "#{prefix} #{Process.pid}-#{rand(1_000_000)}"

    # Creates a workshop as the organizer and returns its id.
    def create_workshop(title: unique, capacity: 1, starts_at: future, poster: nil)
      name, token = organizer.token_from("/workshops/new")
      fields = {name => token, "title" => title, "starts_at" => starts_at, "capacity" => capacity.to_s}
      fields["poster"] = poster if poster
      r = poster ? organizer.post_multipart("/workshops", fields) : organizer.post_form("/workshops", fields)
      assert_includes [302, 303], r.status, "create workshop → #{r.status}: #{r.body[0, 500]}"
      id = r.location[%r{\A/workshops/(\d+)\z}, 1]
      assert id, "redirect after create should be /workshops/:id, got #{r.location}"
      id.to_i
    end

    # Books through the HTML form; returns the response.
    def book_html(c, id)
      name, token = c.token_from("/workshops/#{id}")
      c.post_form("/workshops/#{id}/bookings", {name => token})
    end

    def book_api(c, id)
      c.post_json("/api/workshops/#{id}/bookings", "", headers: c.csrf_header)
    end

    def api_workshop(id) = client.get("/api/workshops/#{id}", headers: {"Accept" => "application/json"})

    def remaining(id) = api_workshop(id).json["remaining"]

    def booking_ids_on_page(c)
      c.get("/bookings").body.scan(%r{/bookings/(\d+)/cancel}).flatten.map(&:to_i)
    end

    def mails_for(booking_id)
      Dir[File.join(MAIL_DIR, "*.eml")].select { |f| File.read(f, encoding: "UTF-8") =~ /^X-Booking-Id: #{booking_id}\r?$/ }
    end

    def wait_until(seconds = 20, step = 0.2)
      deadline = Time.now + seconds
      loop do
        result = yield
        return result if result
        return nil if Time.now > deadline
        sleep step
      end
    end
  end
end

class AcceptanceTest < Minitest::Test
  include Acceptance
  include Acceptance::Helpers
end

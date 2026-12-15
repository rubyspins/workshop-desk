require_relative "helper"
require_relative "ws"

# Live seat counts over a WebSocket (contract/spec.md, "Live seats").
class LiveTest < AcceptanceTest
  # Rules a target cannot meet with its framework's own tools, and why. A failing test
  # listed here is reported as a skip with the reason; a listed test that passes says so,
  # so a gap that closes is noticed.
  KNOWN_GAPS = {}.freeze

  def known_gap(test)
    reason = KNOWN_GAPS.dig(APP, test)
    return yield unless reason
    begin
      yield
      puts "\nnote: #{APP} #{test} passed although it is listed as a known gap (#{reason})"
    rescue Minitest::Assertion, StandardError => e
      skip "KNOWN GAP #{APP}: #{reason} [#{e.message.lines.first&.strip}]"
    end
  end

  def open_live(id, origin: nil)
    status, live = Live.open(id, origin: origin)
    @opened << live if live
    [status, live]
  end

  def setup
    @opened = []
  end

  def teardown
    @opened.each(&:close)
  end

  def test_snapshot_on_open
    known_gap(:snapshot) do
      id = create_workshop(capacity: 2)
      status, live = open_live(id)
      assert_equal 101, status, "upgrade on /workshops/#{id}/live"
      msg = live.next_seats(timeout: 3)
      assert msg, "a seat message right after opening"
      assert_equal({"workshop_id" => id, "remaining" => 2}, msg.slice("workshop_id", "remaining"))
    end
  end

  def test_push_after_booking_and_cancel
    known_gap(:push) do
      id = create_workshop(capacity: 2)
      status, live = open_live(id)
      assert_equal 101, status
      assert_equal 2, live.next_seats(timeout: 3)&.fetch("remaining")
      r = book_api(ken, id)
      assert_equal 201, r.status, r.body
      assert live.await_remaining(1), "pushed remaining 1 within 2 s of a booking"
      gone = ken.delete("/api/bookings/#{r.json["id"]}", headers: ken.csrf_header.merge("Accept" => "application/json"))
      assert_equal 204, gone.status
      assert live.await_remaining(2), "pushed remaining 2 within 2 s of the cancellation"
    end
  end

  def test_refuses_cross_origin
    known_gap(:origin) do
      id = create_workshop
      status, = open_live(id, origin: "http://evil.example")
      assert (400..499).cover?(status), "cross-origin upgrade must be refused with 4xx, got #{status}"
    end
  end

  def test_same_origin_is_allowed
    known_gap(:snapshot) do
      id = create_workshop
      status, = open_live(id, origin: BASE)
      assert_equal 101, status, "same-origin upgrade"
    end
  end

  def test_unknown_workshop_is_404
    known_gap(:unknown) do
      status, = open_live(999_999)
      assert_equal 404, status
    end
  end

  def test_plain_get_is_4xx
    known_gap(:plain_get) do
      path = Live.cable? ? "/cable" : "/workshops/1/live"
      status = client.get(path).status
      assert (400..499).cover?(status), "plain GET #{path} must be 4xx, got #{status}"
    end
  end

  def test_ping_is_answered
    known_gap(:snapshot) do
      id = create_workshop
      status, live = open_live(id)
      assert_equal 101, status
      live.ws.ping("are-you-there")
      assert live.ws.wait_pong(timeout: 3), "pong within 3 s"
    end
  end
end

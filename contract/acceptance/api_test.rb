require_relative "helper"

class ApiTest < AcceptanceTest
  JSON_ACCEPT = { "Accept" => "application/json" }.freeze

  def test_workshop_json_and_conditional_get
    r = client.get("/api/workshops/1", headers: JSON_ACCEPT)
    assert_equal 200, r.status
    assert_match %r{\Aapplication/json}, r["content-type"]
    data = r.json
    %w[id title starts_at capacity remaining].each { |k| assert data.key?(k), "missing #{k}" }
    assert_equal 1, data["id"]
    assert_equal "将棋入門ワークショップ", data["title"]
    assert_match(/\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\dZ\z/, data["starts_at"])
    etag = r["etag"]
    refute_nil etag
    r304 = client.get("/api/workshops/1", headers: JSON_ACCEPT.merge("If-None-Match" => etag))
    assert_equal 304, r304.status
    assert_equal "", r304.body
  end

  def test_etag_changes_when_remaining_changes
    id = create_workshop(capacity: 2)
    before = api_workshop(id)["etag"]
    book_api(mei, id)
    refute_equal before, api_workshop(id)["etag"]
  end

  def test_booking_lifecycle_201_then_204
    id = create_workshop(capacity: 2)
    r = book_api(mei, id)
    assert_equal 201, r.status
    assert_kind_of Integer, r.json["id"]
    d = mei.delete("/api/bookings/#{r.json["id"]}", headers: mei.csrf_header)
    assert_equal 204, d.status
    assert_equal "", d.body
    assert_equal 2, remaining(id)
  end

  def test_error_codes
    assert_api_error client.get("/api/workshops/999999", headers: JSON_ACCEPT), 404, "not_found"
    assert_api_error client.get("/api/nope", headers: JSON_ACCEPT), 404, "not_found"
    assert_api_error client.post_json("/api/workshops/1/bookings", ""), 401, "unauthorized"
    assert_api_error mei.delete("/api/bookings/999999", headers: mei.csrf_header), 404, "not_found"
    bad = mei.post_json("/api/workshops/1/bookings", "{not json", headers: mei.csrf_header)
    assert_api_error bad, 400, "bad_request"
    odd = client.get("/api/workshops/abc", headers: JSON_ACCEPT)
    assert_includes [400, 404], odd.status
  end

  def test_write_without_csrf_header_is_refused
    id = create_workshop(capacity: 2)
    r = mei.post_json("/api/workshops/#{id}/bookings", "")
    assert_includes [400, 403, 422], r.status
    assert_equal 2, remaining(id)
  end

  private

  def assert_api_error(r, status, code)
    assert_equal status, r.status, "#{code}: #{r.body[0, 200]}"
    assert_equal code, r.json["error"]
  end
end

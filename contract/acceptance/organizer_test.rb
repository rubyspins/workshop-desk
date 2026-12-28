require_relative "helper"

class OrganizerTest < AcceptanceTest
  def form_fields(c, path, extra)
    name, token = c.token_from(path)
    { name => token }.merge(extra)
  end

  def test_member_cannot_administer
    assert_equal 403, mei.get("/workshops/new").status
    fields = form_fields(mei, "/workshops", { "title" => "x", "starts_at" => future, "capacity" => "3" })
    assert_equal 403, mei.post_form("/workshops", fields).status
    fields = form_fields(mei, "/workshops/1", {})
    assert_equal 403, mei.post_form("/workshops/1/cancel", fields).status
  end

  def test_validation_errors_rerender_with_422
    [
      { "title" => "", "starts_at" => future, "capacity" => "3" },
      { "title" => "x" * 121, "starts_at" => future, "capacity" => "3" },
      { "title" => "ok", "starts_at" => "not a time", "capacity" => "3" },
      { "title" => "ok", "starts_at" => future, "capacity" => "0" },
      { "title" => "ok", "starts_at" => future, "capacity" => "abc" }
    ].each do |extra|
      r = organizer.post_form("/workshops", form_fields(organizer, "/workshops/new", extra))
      assert_equal 422, r.status, "expected 422 for #{extra.inspect}"
      assert_match(/<form/i, r.body)
    end
  end

  def test_upload_rules
    bad = organizer.post_multipart("/workshops", form_fields(organizer, "/workshops/new",
      { "title" => unique, "starts_at" => future, "capacity" => "2", "poster" => ["x.png", "image/png", fixture("not-an-image.png")] }))
    assert_equal 422, bad.status
    big = organizer.post_multipart("/workshops", form_fields(organizer, "/workshops/new",
      { "title" => unique, "starts_at" => future, "capacity" => "2", "poster" => ["big.png", "image/png", fixture("too-big.png")] }))
    assert_includes [413, 422], big.status
    jpg = create_workshop(poster: ["p.jpg", "image/jpeg", fixture("poster.jpg")])
    r = client.get("/workshops/#{jpg}/poster")
    assert_equal 200, r.status
    assert_match %r{\Aimage/jpe?g}, r["content-type"]
  end

  def test_edit_and_capacity_floor
    id = create_workshop(capacity: 2)
    assert_includes [201, 302, 303], book_api(mei, id).status
    assert_includes [201, 302, 303], book_api(ken, id).status
    low = organizer.post_form("/workshops/#{id}", form_fields(organizer, "/workshops/#{id}/edit",
      { "title" => "Renamed", "starts_at" => future, "capacity" => "1", "_method" => "patch" }))
    assert_equal 422, low.status
    ok = organizer.post_form("/workshops/#{id}", form_fields(organizer, "/workshops/#{id}/edit",
      { "title" => "Renamed #{id}", "starts_at" => future, "capacity" => "3", "_method" => "patch" }))
    assert_includes [302, 303], ok.status
    data = api_workshop(id).json
    assert_equal "Renamed #{id}", data["title"]
    assert_equal 3, data["capacity"]
    assert_equal 1, data["remaining"]
  end

  def test_cancel_blocks_new_bookings
    id = create_workshop(capacity: 5)
    r = organizer.post_form("/workshops/#{id}/cancel", form_fields(organizer, "/workshops/#{id}", {}))
    assert_includes [302, 303], r.status
    b = book_api(mei, id)
    assert_equal 422, b.status
    assert_equal "not_bookable", b.json["error"]
  end
end

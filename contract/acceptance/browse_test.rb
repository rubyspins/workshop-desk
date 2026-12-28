require_relative "helper"

class BrowseTest < AcceptanceTest
  def test_list_shows_seeded_workshops_with_japanese_title
    r = client.get("/workshops")
    assert_equal 200, r.status
    assert_includes r.body, "将棋入門ワークショップ"
    assert_match %r{href="/workshops/1"}, r.body
  end

  def test_search_filters_case_insensitively
    r = client.get("/workshops?q=tsume")
    assert_equal 200, r.status
    assert_includes r.body, "Tsume Shogi Clinic"
    refute_includes r.body, "Opening Theory Review"
  end

  def test_empty_state
    r = client.get("/workshops?q=no-such-workshop-zzz")
    assert_equal 200, r.status
    assert_includes r.body, "No workshops found"
  end

  def test_pagination_ten_per_page
    prefix = unique("Page")
    11.times { |i| create_workshop(title: "#{prefix} #{i}", capacity: 5) }
    q = URI.encode_www_form_component(prefix)
    ids = ->(page) { client.get("/workshops?q=#{q}&page=#{page}").body.scan(%r{href="/workshops/(\d+)"}).flatten.uniq }
    assert_equal 10, ids.call(1).size
    assert_equal 1, ids.call(2).size
    assert_empty ids.call(1) & ids.call(2)
  end

  def test_detail_shows_remaining_seats
    r = client.get("/workshops/1")
    assert_equal 200, r.status
    assert_includes r.body, "将棋入門ワークショップ"
    assert_match(/Remaining seats: \d+/, r.body)
  end

  def test_unknown_workshop_is_404 = assert_equal 404, client.get("/workshops/999999").status

  def test_titles_are_html_escaped
    id = create_workshop(title: "<script>alert(1)</script> & co")
    body = client.get("/workshops/#{id}").body
    refute_includes body, "<script>alert(1)</script>"
    # Named or numeric entities are both correct escaping (Askama emits &#60;).
    assert_match(/&(lt|#60|#x3c);script&(gt|#62|#x3e);/i, body)
  end

  def test_poster_round_trip_and_missing_poster
    png = fixture("poster.png")
    id = create_workshop(poster: ["poster.png", "image/png", png])
    r = client.get("/workshops/#{id}/poster")
    assert_equal 200, r.status
    assert_match %r{\Aimage/png}, r["content-type"]
    assert_equal png.b, r.body.b
    assert_match %r{<img[^>]+/workshops/#{id}/poster}, client.get("/workshops/#{id}").body
    assert_equal 404, client.get("/workshops/1/poster").status
  end
end

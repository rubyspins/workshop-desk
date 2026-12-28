require_relative "helper"

class BookingTest < AcceptanceTest
  def test_book_through_html_then_my_bookings
    id = create_workshop(capacity: 2, title: unique("Book"))
    r = book_html(mei, id)
    assert_includes [302, 303], r.status, r.body[0, 300]
    assert_equal "/bookings", r.location
    page = mei.get("/bookings")
    assert_equal 200, page.status
    assert_includes page.body, api_workshop(id).json["title"]
    assert_equal 1, remaining(id)
  end

  def test_duplicate_and_sold_out_are_409
    id = create_workshop(capacity: 1)
    assert_equal 201, book_api(mei, id).status
    dup = book_api(mei, id)
    assert_equal 409, dup.status
    assert_equal "already_booked", dup.json["error"]
    full = book_api(ken, id)
    assert_equal 409, full.status
    assert_equal "sold_out", full.json["error"]
  end

  def test_seeded_full_and_past_workshops
    assert_equal "sold_out", book_api(mei, 2).json["error"]
    past = book_api(mei, 3)
    assert_equal 422, past.status
    assert_equal "not_bookable", past.json["error"]
  end

  def test_html_errors_are_helpful
    id = create_workshop(capacity: 1)
    book_api(ken, id)
    r = book_html(mei, id)
    assert_includes [409, 422, 302, 303], r.status
    page = mei.follow(r)
    assert_match(/full|sold out|no seats/i, page.body)
  end

  def test_cancellation_frees_the_seat_and_only_owner_may_cancel
    id = create_workshop(capacity: 1)
    created = book_api(mei, id)
    booking = created.json["id"]
    name, token = ken.token_from("/workshops")
    assert_equal 403, ken.post_form("/bookings/#{booking}/cancel", { name => token }).status
    assert_equal 403, ken.delete("/api/bookings/#{booking}", headers: ken.csrf_header).status
    assert_equal 0, remaining(id)
    assert_includes booking_ids_on_page(mei), booking
    name, token = mei.token_from("/bookings")
    r = mei.post_form("/bookings/#{booking}/cancel", { name => token })
    assert_includes [302, 303], r.status
    assert_equal 1, remaining(id)
    refute_includes booking_ids_on_page(mei), booking
    assert_equal 201, book_api(ken, id).status
  end

  # Two members race for the last seat. Both requests are released together by a barrier,
  # repeated a few times so a lucky schedule cannot hide a missing transaction.
  def test_last_seat_race_has_exactly_one_winner
    5.times do
      id = create_workshop(capacity: 1)
      clients = [mei, ken]
      headers = clients.map(&:csrf_header)
      barrier = Queue.new
      threads = clients.each_with_index.map do |c, i|
        Thread.new do
          barrier.pop
          c.post_json("/api/workshops/#{id}/bookings", "", headers: headers[i]).status
        end
      end
      2.times { barrier << :go }
      statuses = threads.map(&:value).sort
      assert_equal [201, 409], statuses, "workshop #{id}"
      assert_equal 0, remaining(id)
    end
  end
end

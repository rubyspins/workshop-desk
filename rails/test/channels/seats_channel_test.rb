require "test_helper"

class SeatsChannelTest < ActionCable::Channel::TestCase
  test "subscribing sends the current count and streams the workshop" do
    workshop = workshops(:one_seat)
    subscribe workshop_id: workshop.id
    assert subscription.confirmed?
    assert_has_stream_for workshop
    assert_equal({"workshop_id" => workshop.id, "remaining" => workshop.remaining}, transmissions.last)
  end

  test "an unknown workshop is rejected" do
    subscribe workshop_id: 0
    assert subscription.rejected?
  end

  test "a booking and its cancellation broadcast the new count" do
    workshop = workshops(:one_seat)
    user = users(:ken)
    before = workshop.remaining
    booking = nil
    assert_broadcast_on(SeatsChannel.broadcasting_for(workshop), workshop_id: workshop.id, remaining: before - 1) do
      booking = Booking.book!(workshop, user)
    end
    assert_broadcast_on(SeatsChannel.broadcasting_for(workshop), workshop_id: workshop.id, remaining: before) do
      booking.destroy!
    end
  end
end

class ApplicationCable::ConnectionTest < ActionCable::Connection::TestCase
  test "a signed-out visitor connects without a user" do
    connect
    assert_nil connection.current_user
  end
end

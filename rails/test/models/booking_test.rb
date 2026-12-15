require "test_helper"

class BookingTest < ActiveSupport::TestCase
  include ActiveJob::TestHelper
  def refusal(workshop, user)
    Booking.book!(workshop, user)
    "booked"
  rescue Booking::Refused => e
    "#{e.status} #{e.code}"
  end

  test "booking rules" do
    assert_equal "409 sold_out", refusal(workshops(:full), users(:mei))
    assert_equal "422 not_bookable", refusal(workshops(:past), users(:mei))
    assert_equal "booked", refusal(workshops(:one_seat), users(:mei))
    assert_equal "409 already_booked", refusal(workshops(:one_seat), users(:mei))
    assert_equal "409 sold_out", refusal(workshops(:one_seat), users(:ken))
  end

  test "a booking commits its confirmation and enqueues delivery" do
    assert_enqueued_with(job: DeliverConfirmationJob) do
      booking = Booking.book!(workshops(:one_seat), users(:mei))
      assert_equal "pending", booking.confirmation.status
    end
  end
end

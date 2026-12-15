require "test_helper"

class BookingsControllerTest < ActionDispatch::IntegrationTest
  test "member books and cancels" do
    sign_in_as users(:mei)
    post workshop_bookings_path(workshops(:one_seat))
    assert_redirected_to bookings_path
    booking = users(:mei).bookings.last
    post cancel_booking_path(booking)
    assert_redirected_to bookings_path
    assert_equal 1, workshops(:one_seat).remaining
  end

  test "another member cannot cancel" do
    sign_in_as users(:mei)
    post cancel_booking_path(bookings(:ken_full))
    assert_response :forbidden
  end
end

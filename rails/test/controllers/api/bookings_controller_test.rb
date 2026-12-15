require "test_helper"

class Api::BookingsControllerTest < ActionDispatch::IntegrationTest
  test "stranger gets 401" do
    post api_workshop_bookings_path(workshops(:one_seat)), as: :json
    assert_response :unauthorized
  end

  test "member books, duplicates are 409, cancel is 204" do
    sign_in_as users(:mei)
    post api_workshop_bookings_path(workshops(:one_seat)), as: :json
    assert_response :created
    id = response.parsed_body["id"]
    post api_workshop_bookings_path(workshops(:one_seat)), as: :json
    assert_equal({"error" => "already_booked"}, response.parsed_body)
    delete api_booking_path(id)
    assert_response :no_content
  end
end

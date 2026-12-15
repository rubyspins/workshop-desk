require "test_helper"

class Api::WorkshopsControllerTest < ActionDispatch::IntegrationTest
  test "json and conditional get" do
    workshop = workshops(:one_seat)
    get api_workshop_path(workshop)
    assert_equal %w[id title starts_at capacity remaining room], response.parsed_body.keys
    get api_workshop_path(workshop), headers: {"If-None-Match" => response.headers["ETag"]}
    assert_response :not_modified
  end

  test "unknown workshop and route are JSON 404s" do
    get api_workshop_path(id: 0)
    assert_equal({"error" => "not_found"}, response.parsed_body)
    get "/api/nope"
    assert_response :not_found
  end
end

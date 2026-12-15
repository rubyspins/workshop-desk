require "test_helper"

class WorkshopsControllerTest < ActionDispatch::IntegrationTest
  test "index, search and empty state" do
    get workshops_path
    assert_response :success
    assert_match "将棋入門ワークショップ", response.body
    get workshops_path(q: "zzz")
    assert_match "No workshops found", response.body
  end

  test "members cannot administer" do
    sign_in_as users(:mei)
    get new_workshop_path
    assert_response :forbidden
  end

  test "organizer creates a workshop with a poster" do
    sign_in_as users(:organizer)
    post workshops_path, params: {title: "Kifu", starts_at: "2030-01-01T10:00", capacity: "3",
                                  poster: fixture_file_upload("poster.png", "image/png")}
    workshop = Workshop.order(:id).last
    assert_redirected_to workshop_path(workshop)
    assert workshop.poster.attached?
    get poster_workshop_path(workshop)
    assert_equal "image/png", response.media_type
  end

  test "invalid workshop re-renders with 422" do
    sign_in_as users(:organizer)
    post workshops_path, params: {title: "", starts_at: "soon", capacity: "0"}
    assert_response :unprocessable_entity
  end
end

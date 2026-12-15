require "test_helper"

class SessionsControllerTest < ActionDispatch::IntegrationTest
  setup { @user = users(:mei) }

  test "new" do
    get login_path
    assert_response :success
  end

  test "create with valid credentials" do
    post login_path, params: { email: @user.email, password: "password" }
    assert_redirected_to root_url
    assert cookies[:session_id]
  end

  test "create with invalid credentials" do
    post login_path, params: { email: @user.email, password: "wrong" }
    assert_response :unprocessable_entity
    assert_nil cookies[:session_id]
  end

  test "destroy" do
    sign_in_as(@user)
    post logout_path
    assert_redirected_to workshops_path
    assert_empty cookies[:session_id]
  end
end

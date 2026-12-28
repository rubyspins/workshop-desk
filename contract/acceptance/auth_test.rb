require_relative "helper"

class AuthTest < AcceptanceTest
  def test_login_rotates_session_and_logout_ends_it
    c = client
    name, token = c.token_from("/login")
    before = c.cookies.dup
    r = c.post_form("/login", { name => token, "email" => MEI, "password" => "password" })
    assert_includes [302, 303], r.status
    changed = c.cookies.select { |k, v| before[k] != v }
    refute_empty changed, "login must issue a new session cookie"
    unless before.empty?
      assert(before.none? { |k, v| c.cookies[k] == v && k =~ /sess|_session|road|rack/i },
        "session cookie value must change on login (rotation)")
    end
    assert_equal 200, c.get("/bookings").status
    out = c.sign_out
    assert_includes [302, 303], out.status
    after = c.get("/bookings")
    assert_includes [302, 303], after.status
    assert_match %r{/login}, after.location
  end

  def test_wrong_password_does_not_sign_in
    c = client
    name, token = c.token_from("/login")
    r = c.post_form("/login", { name => token, "email" => MEI, "password" => "nope" })
    assert_includes [401, 422, 200], r.status
    assert_includes [302, 303], c.get("/bookings").status
  end

  def test_signed_out_is_sent_to_login
    r = client.get("/bookings")
    assert_includes [302, 303], r.status
    assert_match %r{/login}, r.location
    r = client.get("/workshops/new")
    assert_includes [302, 303], r.status
  end

  def test_form_post_without_csrf_token_is_refused
    c = mei
    id = create_workshop(capacity: 3)
    r = c.post_form("/workshops/#{id}/bookings", {})
    assert_includes [400, 403, 422], r.status
    assert_equal 3, remaining(id)
  end

  def test_login_without_csrf_token_is_refused
    c = client
    c.get("/login")
    r = c.post_form("/login", { "email" => MEI, "password" => "password" })
    assert_includes [400, 403, 422], r.status
  end
end

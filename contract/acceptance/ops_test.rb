require_relative "helper"

class OpsTest < AcceptanceTest
  def test_liveness_and_readiness
    up = client.get("/up")
    assert_equal 200, up.status
    assert_equal({"status" => "ok"}, up.json)
    assert_equal 200, client.get("/ready").status
  end

  def test_unknown_html_route_is_404
    assert_equal 404, client.get("/definitely/not/here").status
  end

  def test_error_page_hides_internals
    r = client.get("/__test__/boom")
    skip "/__test__/boom disabled in this mode" if r.status == 404
    assert_equal 500, r.status
    if DEPLOYED
      refute_match(/\.rb:\d+|\.rs:\d+|backtrace|Traceback/i, r.body)
    end
  end

  def test_request_log_has_no_credentials
    path = ENV["APP_LOG"]
    skip "APP_LOG not given" unless path && File.exist?(path)
    c = client
    name, token = c.token_from("/login")
    c.post_form("/login", {name => token, "email" => MEI, "password" => "s3cr3t-pa55"})
    sleep 0.5
    log = File.read(path, encoding: "UTF-8", invalid: :replace)
    refute_includes log, "s3cr3t-pa55"
    refute_includes log, token
    c.cookies.each_value { |v| refute_includes log, v if v.size > 12 }
    assert_match(%r{/login}, log, "requests should be logged")
  end
end

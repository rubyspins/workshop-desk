# frozen_string_literal: true

require "hanami"
require "rack/method_override"

module Desk
  class App < Hanami::App
    # Cookie sessions turn on Hanami's CSRF protection for every action (field `_csrf_token`,
    # header `X-CSRF-Token`).
    config.actions.sessions = :cookie, {
      key: "desk.session",
      secret: settings.secret_key_base,
      same_site: "Lax",
      httponly: true,
      secure: ENV["COOKIE_SECURE"] == "1",
      expire_after: 14 * 24 * 60 * 60
    }

    # HTML forms send PATCH as POST + `_method=patch`.
    config.middleware.use Rack::MethodOverride

    # Hide the CSRF token and session cookie values in params logging as well.
    config.logger.filters += %w[csrf]
  end
end

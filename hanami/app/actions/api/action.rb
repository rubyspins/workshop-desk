# auto_register: false
# frozen_string_literal: true

module Desk
  module Actions
    module API
      # JSON endpoints: errors are `{"error": code}`. A signed-out write skips the CSRF check so
      # it can answer 401 rather than 403.
      class Action < Desk::Action
        config.formats.accepted = [:json]
        config.formats.default = :json

        handle_exception NotFound => :handle_not_found,
                         Forbidden => :handle_forbidden,
                         Hanami::Action::BodyParsingError => :handle_bad_request

        private

        def verify_csrf_token?(request, response)
          super && !request.session[:user_id].nil?
        end

        def require_api_user!(request, response)
          error(response, 401, "unauthorized") unless current_user(request)
        end

        def error(response, status, code)
          response.format = :json
          halt status, JSON.generate(error: code)
        end

        def handle_not_found(_request, response, _exception) = error(response, 404, "not_found")
        def handle_forbidden(_request, response, _exception) = error(response, 403, "forbidden")
        def handle_invalid_csrf_token(_request, response) = error(response, 403, "forbidden")
        def handle_bad_request(_request, response, _exception) = error(response, 400, "bad_request")
      end
    end
  end
end

# auto_register: false
# frozen_string_literal: true

require "hanami/action"
require "dry/monads"

module Desk
  class Action < Hanami::Action
    # Provide `Success` and `Failure` for pattern matching on operation results
    include Dry::Monads[:result]
    include Deps["repos.user_repo", forbidden_view: "views.message"]

    config.formats.accept :html

    NotFound = Class.new(StandardError)
    Forbidden = Class.new(StandardError)

    handle_exception NotFound => :handle_not_found,
                     Forbidden => :handle_forbidden

    private

    # The signed-in user, looked up once per request (views share it through the same env key).
    def current_user(request)
      request.env.fetch("desk.current_user") do
        id = request.session[:user_id]
        request.env["desk.current_user"] = id && user_repo.find(id)
      end
    end

    def require_user!(request, response)
      response.redirect_to("/login", status: 303) unless current_user(request)
    end

    def require_organizer!(request, response)
      require_user!(request, response)
      raise Forbidden unless current_user(request).organizer?
    end

    def require_member!(request, response)
      require_user!(request, response)
      raise Forbidden unless current_user(request).member?
    end

    def handle_not_found(_request, response, _exception)
      response.status = 404
      response.render(forbidden_view, heading: "Not found", text: "There is nothing at this address.")
    end

    def handle_forbidden(_request, response, _exception)
      response.status = 403
      response.render(forbidden_view, heading: "Forbidden", text: "You are not allowed to do that.")
    end

    # Hanami's documented hook for a missing or wrong CSRF token (its default raises, which is a 500).
    def handle_invalid_csrf_token(_request, response)
      response.session.clear
      response.status = 403
      response.render(forbidden_view, heading: "Forbidden", text: "The form expired. Please go back and try again.")
      halt 403
    end
  end
end

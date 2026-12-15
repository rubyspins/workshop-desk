module Api
  class BaseController < ApplicationController
    allow_unauthenticated_access
    # A stranger's write is 401 before the CSRF check can say 403.
    prepend_before_action :require_api_user, unless: -> { request.get? || request.head? }

    rescue_from ActiveRecord::RecordNotFound, with: -> { api_error(:not_found, "not_found") }
    rescue_from ActionController::InvalidAuthenticityToken, with: -> { api_error(:forbidden, "forbidden") }
    rescue_from ActionDispatch::Http::Parameters::ParseError, with: -> { api_error(:bad_request, "bad_request") }
    rescue_from Booking::Refused, with: ->(e) { api_error(e.status, e.code) }

    private

    def require_api_user
      api_error(:unauthorized, "unauthorized") unless resume_session
    end

    def api_error(status, code) = render(json: {error: code}, status: status)
  end
end

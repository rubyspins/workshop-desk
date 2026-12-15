module Api
  class ErrorsController < BaseController
    skip_forgery_protection
    skip_before_action :require_api_user, raise: false

    def not_found = api_error(:not_found, "not_found")
  end
end

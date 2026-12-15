# frozen_string_literal: true

module Desk
  module Actions
    module API
      class Missing < API::Action
        def handle(_request, _response) = raise(Desk::Action::NotFound)

        private

        def verify_csrf_token?(*) = false
      end
    end
  end
end

# frozen_string_literal: true

module Desk
  module Actions
    module Health
      # A deliberate unhandled error, to check the 500 page. Off in production unless
      # WORKSHOP_TEST_ROUTES=1.
      class Boom < Desk::Action
        include Deps["settings"]

        def handle(_request, _response)
          raise NotFound if Hanami.env?(:production) && !settings.workshop_test_routes

          raise "boom: a deliberate unhandled error"
        end
      end
    end
  end
end

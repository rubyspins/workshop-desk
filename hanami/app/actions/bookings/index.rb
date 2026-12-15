# frozen_string_literal: true

module Desk
  module Actions
    module Bookings
      class Index < Desk::Action
        include Deps["repos.booking_repo"]
        before :require_user!

        def handle(request, response)
          response[:bookings] = booking_repo.for_user(current_user(request).id)
        end
      end
    end
  end
end

# frozen_string_literal: true

module Desk
  module Actions
    module API
      module Bookings
        class Destroy < API::Action
          include Deps["repos.booking_repo"]

          before :require_api_user!

          def handle(request, response)
            booking = booking_repo.find(request.params[:id]) or raise NotFound
            raise Forbidden unless booking.user_id == current_user(request).id

            booking_repo.delete(booking.id)
            response.status = 204
            response.body = ""
          end
        end
      end
    end
  end
end

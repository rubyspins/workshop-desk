# frozen_string_literal: true

module Desk
  module Actions
    module Bookings
      class Cancel < Desk::Action
        include Deps["repos.booking_repo"]

        before :require_user!

        def handle(request, response)
          booking = booking_repo.find(request.params[:id]) or raise NotFound
          raise Forbidden unless booking.user_id == current_user(request).id

          booking_repo.delete(booking.id)
          response.redirect_to "/bookings", status: 303
        end
      end
    end
  end
end

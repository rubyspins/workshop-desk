# frozen_string_literal: true

module Desk
  module Actions
    module Bookings
      class Create < Desk::Action
        include Deps["repos.workshop_repo", book: "bookings.book", show: "views.workshops.show"]

        before :require_member!

        MESSAGES = {
          sold_out: "Sorry, this workshop is full: no seats left.",
          already_booked: "You have already booked this workshop.",
          not_bookable: "This workshop can no longer be booked."
        }.freeze
        STATUS = { sold_out: 409, already_booked: 409, not_bookable: 422 }.freeze

        def handle(request, response)
          case book.call(workshop_id: request.params[:id].to_i, user_id: current_user(request).id)
          in Success(_)
            response.redirect_to "/bookings", status: 303
          in Failure(:not_found)
            raise NotFound
          in Failure(code)
            response.status = STATUS.fetch(code)
            response.render(show, workshop: workshop_repo.find(request.params[:id]), error: MESSAGES.fetch(code))
          end
        end
      end
    end
  end
end

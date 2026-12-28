# frozen_string_literal: true

module Desk
  module Actions
    module API
      module Bookings
        class Create < API::Action
          include Deps[book: "bookings.book"]

          before :require_api_user!

          STATUS = { not_found: 404, already_booked: 409, sold_out: 409, not_bookable: 422 }.freeze

          def handle(request, response)
            user = current_user(request)
            raise Forbidden unless user.member?

            case book.call(workshop_id: request.params[:id].to_i, user_id: user.id)
            in Success(booking)
              response.status = 201
              response.body = JSON.generate(id: booking.id)
            in Failure(code)
              error(response, STATUS.fetch(code), code.to_s)
            end
          end
        end
      end
    end
  end
end

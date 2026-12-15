# frozen_string_literal: true

module Desk
  module Bookings
    # Books one seat. Success(booking) or Failure(:not_found | :not_bookable | :already_booked |
    # :sold_out). The checks and the insert run in one BEGIN IMMEDIATE transaction, so they hold
    # SQLite's write lock together; a failed step rolls it back.
    class Book < Desk::Operation
      include Deps["repos.workshop_repo", "repos.booking_repo"]

      def call(workshop_id:, user_id:)
        transaction(mode: :immediate) do
          workshop = step find(workshop_id)
          step check(workshop, user_id)
          booking_repo.create_with_confirmation(workshop_id:, user_id:)
        end
      rescue ROM::SQL::UniqueConstraintError
        Failure(:already_booked)
      end

      private

      def find(id)
        workshop = workshop_repo.find(id)
        workshop ? Success(workshop) : Failure(:not_found)
      end

      def check(workshop, user_id)
        return Failure(:not_bookable) unless workshop.bookable?
        return Failure(:already_booked) if booking_repo.booked?(workshop_id: workshop.id, user_id:)
        return Failure(:sold_out) if workshop.remaining <= 0

        Success(workshop)
      end
    end
  end
end

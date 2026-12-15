# frozen_string_literal: true

module Desk
  module Repos
    class BookingRepo < Desk::DB::Repo
      def find(id) = bookings.by_pk(id).one

      # The signed-in user's bookings with their workshops, soonest first.
      def for_user(user_id)
        bookings.where(user_id: user_id).combine(:workshop).to_a
          .sort_by { |b| [b.workshop.starts_at, b.id] }
      end

      def delete(id) = bookings.by_pk(id).delete


      def booked?(workshop_id:, user_id:) = bookings.where(workshop_id:, user_id:).exist?
      def count_for(workshop_id) = bookings.where(workshop_id:).count

      # The booking and its pending confirmation (the outbox row) commit together.
      def create_with_confirmation(workshop_id:, user_id:)
        now = Time.now.utc
        booking = bookings.command(:create).call(workshop_id:, user_id:, created_at: now)
        confirmations.command(:create).call(booking_id: booking.id, created_at: now)
        booking
      end
    end
  end
end

# frozen_string_literal: true

module Desk
  module Structs
    class Workshop < Desk::DB::Struct
      def canceled? = !canceled_at.nil?
      def bookable?(now = Time.now.utc) = !canceled? && starts_at > now

      # Seats left, when the struct was loaded with the `booked` count (see Relations::Workshops).
      def remaining = capacity - attributes.fetch(:booked)
    end
  end
end

# frozen_string_literal: true

module Desk
  module Repos
    class ConfirmationRepo < Desk::DB::Repo
      MAX_ATTEMPTS = 5

      # Pending confirmations with the booking, its user and its workshop.
      def pending(limit: 20)
        confirmations.where(status: "pending").order(:id).limit(limit)
          .combine(booking: [:user, :workshop]).to_a
      end

      def sent(id, attempts:)
        confirmations.by_pk(id).update(status: "sent", attempts:, sent_at: Time.now.utc, last_error: nil)
      end

      def failed(id, attempts:, error:)
        status = attempts >= MAX_ATTEMPTS ? "failed" : "pending"
        confirmations.by_pk(id).update(status:, attempts:, last_error: error)
        status
      end
    end
  end
end

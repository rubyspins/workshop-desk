# frozen_string_literal: true

module Desk
  module Confirmations
    # One worker pass: sends each pending confirmation through the BookingConfirmed mailer and
    # records the outcome. A failed attempt stays pending until MAX_ATTEMPTS. Returns the number
    # of confirmations handled.
    class Deliver < Desk::Operation
      include Deps["repos.confirmation_repo", "mailers.booking_confirmed", "settings", "logger"]

      TransientFailure = Class.new(StandardError)

      def call
        rows = confirmation_repo.pending
        rows.each { |confirmation| deliver(confirmation) }
        rows.size
      end

      private

      def deliver(confirmation)
        attempts = confirmation.attempts + 1
        if settings.workshop_fail_mail_once && confirmation.attempts.zero?
          raise TransientFailure, "simulated transient mail failure"
        end

        booking = confirmation.booking
        result = booking_confirmed.deliver(booking:, user: booking.user, workshop: booking.workshop)
        raise result.error || TransientFailure.new("delivery failed") unless result.success?

        confirmation_repo.sent(confirmation.id, attempts:)
        logger.info("worker: sent confirmation #{confirmation.id}")
      rescue => error
        status = confirmation_repo.failed(confirmation.id, attempts:, error: error.message)
        logger.warn("worker: confirmation #{confirmation.id} attempt #{attempts} failed (#{error.message}); #{status}")
      end
    end
  end
end

# Sends one booking confirmation. Solid Queue runs it in bin/jobs, outside the request,
# and retries transient failures. A confirmation already sent is skipped, and the sink
# names each file after the confirmation, so a retry never shows a second mail.
class DeliverConfirmationJob < ApplicationJob
  class TransientFailure < StandardError; end

  queue_as :default
  retry_on TransientFailure, wait: 1.second, attempts: 5
  discard_on ActiveJob::DeserializationError # the booking was canceled before delivery

  def perform(confirmation)
    return if confirmation.sent?
    confirmation.increment!(:attempts)
    if ENV["WORKSHOP_FAIL_MAIL_ONCE"] == "1" && executions == 1
      confirmation.update!(last_error: "simulated transient mail failure")
      raise TransientFailure, "simulated transient mail failure"
    end
    ConfirmationMailer.with(confirmation: confirmation).booked.deliver_now
    confirmation.update!(status: "sent", sent_at: Time.current, last_error: nil)
  end
end

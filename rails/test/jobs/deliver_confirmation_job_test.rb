require "test_helper"

class DeliverConfirmationJobTest < ActiveJob::TestCase
  test "a transient failure is retried, then the mail is sent once" do
    ENV["WORKSHOP_FAIL_MAIL_ONCE"] = "1"
    booking = Booking.create!(workshop: workshops(:one_seat), user: users(:mei))
    perform_enqueued_jobs do
      DeliverConfirmationJob.perform_later(booking.confirmation)
    end
    assert_equal "sent", booking.confirmation.reload.status
    assert_equal 2, booking.confirmation.attempts
    assert_equal 1, ActionMailer::Base.deliveries.count { |m| m.header["X-Booking-Id"].value == booking.id.to_s }
  ensure
    ENV.delete("WORKSHOP_FAIL_MAIL_ONCE")
  end
end

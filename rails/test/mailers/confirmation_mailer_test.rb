require "test_helper"

class ConfirmationMailerTest < ActionMailer::TestCase
  test "booked" do
    confirmation = confirmations(:ken_full)
    mail = ConfirmationMailer.with(confirmation: confirmation).booked
    assert_equal "Booking confirmed: Tsume Shogi Clinic", mail.subject
    assert_equal ["ken@example.test"], mail.to
    assert_equal confirmation.booking.id.to_s, mail.header["X-Booking-Id"].value
    assert_match "Tsume Shogi Clinic", mail.text_part.body.to_s
  end
end

# Preview all emails at http://localhost:3000/rails/mailers/confirmation_mailer
class ConfirmationMailerPreview < ActionMailer::Preview
  def booked
    ConfirmationMailer.with(confirmation: Confirmation.first).booked
  end
end

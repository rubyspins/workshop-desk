class ConfirmationMailer < ApplicationMailer
  def booked
    @confirmation = params[:confirmation]
    @booking = @confirmation.booking
    @user = @booking.user
    @workshop = @booking.workshop
    headers["X-Booking-Id"] = @booking.id.to_s
    headers["X-Confirmation-Id"] = @confirmation.id.to_s
    mail to: email_address_with_name(@user.email, @user.name), subject: "Booking confirmed: #{@workshop.title}"
  end
end

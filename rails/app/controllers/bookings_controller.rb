class BookingsController < ApplicationController
  def index
    @bookings = current_user.bookings.includes(:workshop).order("workshops.starts_at", :id).references(:workshop)
  end

  def create
    @workshop = Workshop.find(params.expect(:workshop_id))
    return head :forbidden unless current_user.member?
    Booking.book!(@workshop, current_user)
    redirect_to bookings_path, status: :see_other
  rescue Booking::Refused => e
    flash.now[:alert] = Booking::MESSAGES.fetch(e.code)
    render "workshops/show", status: e.status
  end

  def cancel
    booking = Booking.find(params.expect(:id))
    if booking.user != current_user
      return render "shared/message", status: :forbidden, locals: {heading: "Forbidden", text: "That booking is not yours."}
    end
    booking.destroy!
    redirect_to bookings_path, status: :see_other
  end
end

module Api
  class BookingsController < BaseController
    def create
      return api_error(:forbidden, "forbidden") unless current_user.member?
      params.to_unsafe_h # parse a JSON body now: malformed JSON answers 400
      booking = Booking.book!(Workshop.find(params.expect(:workshop_id)), current_user)
      render json: {id: booking.id}, status: :created
    end

    def destroy
      booking = Booking.find(params.expect(:id))
      return api_error(:forbidden, "forbidden") if booking.user != current_user
      booking.destroy!
      head :no_content
    end
  end
end

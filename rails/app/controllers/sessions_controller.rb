class SessionsController < ApplicationController
  allow_unauthenticated_access only: %i[ new create ]
  rate_limit to: ENV.fetch("LOGIN_RATE_LIMIT", 10).to_i, within: 3.minutes, only: :create,
             with: -> { redirect_to login_path, alert: "Try again later." }

  def new
  end

  def create
    if user = User.authenticate_by(params.permit(:email, :password))
      reset_session # also drops the pre-login CSRF token
      start_new_session_for user
      redirect_to after_authentication_url, status: :see_other
    else
      flash.now[:alert] = "Wrong email or password."
      render :new, status: :unprocessable_entity
    end
  end

  def destroy
    terminate_session
    redirect_to workshops_path, status: :see_other
  end
end

# frozen_string_literal: true

module Desk
  module Actions
    module Sessions
      class Create < Desk::Action
        include Deps[form: "views.sessions.new"]

        def handle(request, response)
          user = user_repo.authenticate(request.params[:email], request.params[:password])
          unless user
            response.status = 422
            return response.render(form, email: request.params[:email].to_s, error: "Wrong email or password.")
          end

          request.env["rack.session.options"][:renew] = true # a new session id for the signed-in user
          response.session.clear
          response.session[:user_id] = user.id
          response.redirect_to "/workshops", status: 303
        end
      end
    end
  end
end

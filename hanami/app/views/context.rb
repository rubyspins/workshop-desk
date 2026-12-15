# auto_register: false
# frozen_string_literal: true

module Desk
  module Views
    class Context < Hanami::View::Context
      include Deps["repos.user_repo"]

      # The signed-in user; the same per-request lookup as Desk::Action#current_user.
      def current_user
        env = request.env
        env.fetch("desk.current_user") do
          id = session[:user_id]
          env["desk.current_user"] = id && user_repo.find(id)
        end
      end
    end
  end
end

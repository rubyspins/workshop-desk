# frozen_string_literal: true

module Desk
  module Actions
    module Sessions
      class Destroy < Desk::Action
        def handle(_request, response)
          response.session.clear
          response.redirect_to "/workshops", status: 303
        end
      end
    end
  end
end

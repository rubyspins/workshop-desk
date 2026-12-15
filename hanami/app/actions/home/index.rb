# frozen_string_literal: true

module Desk
  module Actions
    module Home
      class Index < Desk::Action
        def handle(_request, response)
          response.redirect_to "/workshops", status: 303
        end
      end
    end
  end
end

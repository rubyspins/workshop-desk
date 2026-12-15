# frozen_string_literal: true

module Desk
  module Actions
    module Sessions
      class New < Desk::Action
        def handle(_request, response)
          response[:email] = ""
          response[:error] = nil
        end
      end
    end
  end
end

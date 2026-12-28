# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class New < Desk::Action
        before :require_organizer!

        def handle(_request, response)
          response[:values] = { capacity: 10 }
          response[:errors] = []
        end
      end
    end
  end
end

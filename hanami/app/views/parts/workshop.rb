# auto_register: false
# frozen_string_literal: true

module Desk
  module Views
    module Parts
      class Workshop < Desk::Views::Part
        def path = "/workshops/#{id}"
        def starts = helpers.human_time(starts_at)
        def seats_label = canceled? ? "canceled" : "#{remaining} of #{capacity} seats left"
      end
    end
  end
end

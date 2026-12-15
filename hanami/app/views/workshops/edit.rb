# frozen_string_literal: true

module Desk
  module Views
    module Workshops
      class Edit < Desk::View
        expose :workshop, decorate: true
        expose :values, :errors
      end
    end
  end
end

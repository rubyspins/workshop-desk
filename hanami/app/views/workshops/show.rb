# frozen_string_literal: true

module Desk
  module Views
    module Workshops
      class Show < Desk::View
        expose :workshop, decorate: true
        expose :error, default: nil
      end
    end
  end
end

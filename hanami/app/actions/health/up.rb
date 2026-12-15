# frozen_string_literal: true

module Desk
  module Actions
    module Health
      # Liveness: the process answers.
      class Up < Desk::Action
        config.formats.accepted = [:json]
        config.formats.default = :json

        def handle(_request, response)
          response.body = JSON.generate(status: "ok")
        end
      end
    end
  end
end

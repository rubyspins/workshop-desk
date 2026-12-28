# frozen_string_literal: true

require "sequel"

module Desk
  module Actions
    module Health
      # Readiness: the database answers and every migration in config/db/migrate is applied.
      class Ready < Desk::Action
        include Deps["db.gateway"]

        config.formats.accepted = [:json]
        config.formats.default = :json

        MIGRATIONS = File.expand_path("../../../config/db/migrate", __dir__)

        def handle(_request, response)
          Sequel.extension :migration
          if Sequel::Migrator.is_current?(gateway.connection, MIGRATIONS)
            response.body = JSON.generate(status: "ready")
          else
            response.status = 503
            response.body = JSON.generate(status: "migrations pending")
          end
        end
      end
    end
  end
end

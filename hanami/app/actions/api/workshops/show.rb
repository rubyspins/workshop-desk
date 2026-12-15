# frozen_string_literal: true

module Desk
  module Actions
    module API
      module Workshops
        class Show < API::Action
          include Deps["repos.workshop_repo"]

          def handle(request, response)
            workshop = workshop_repo.find(request.params[:id]) or raise NotFound
            data = {
              id: workshop.id, title: workshop.title, starts_at: workshop.starts_at.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
              capacity: workshop.capacity, remaining: workshop.remaining, room: workshop.room
            }
            response.headers["Cache-Control"] = "private, max-age=0"
            response.fresh etag: %("workshop-#{workshop.id}-#{workshop.updated_at.to_f}-#{data[:remaining]}-v1")
            response.body = JSON.generate(data)
          end
        end
      end
    end
  end
end

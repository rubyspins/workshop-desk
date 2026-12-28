# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class Edit < Desk::Action
        include Deps["repos.workshop_repo"]

        before :require_organizer!

        def handle(request, response)
          workshop = workshop_repo.find(request.params[:id]) or raise NotFound
          response[:workshop] = workshop
          response[:values] = { title: workshop.title, capacity: workshop.capacity,
                               starts_at: workshop.starts_at.utc.strftime("%Y-%m-%dT%H:%M") }
          response[:errors] = []
        end
      end
    end
  end
end

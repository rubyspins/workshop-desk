# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class Cancel < Desk::Action
        include Deps["repos.workshop_repo"]

        before :require_organizer!

        def handle(request, response)
          workshop = workshop_repo.find(request.params[:id]) or raise NotFound
          workshop_repo.cancel(workshop.id)
          response.redirect_to "/workshops/#{workshop.id}", status: 303
        end
      end
    end
  end
end

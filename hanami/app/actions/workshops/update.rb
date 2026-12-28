# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class Update < Desk::Action
        include Deps["repos.workshop_repo", save: "workshops.save", form: "views.workshops.edit"]

        before :require_organizer!

        def handle(request, response)
          workshop = workshop_repo.find(request.params[:id]) or raise NotFound
          case save.call(request.params.to_h, id: workshop.id)
          in Success(_)
            response.redirect_to "/workshops/#{workshop.id}", status: 303
          in Failure[:invalid, errors]
            response.status = 422
            response.render(form, workshop:, values: {}, errors:)
          end
        end
      end
    end
  end
end

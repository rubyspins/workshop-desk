# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class Create < Desk::Action
        include Deps[save: "workshops.save", form: "views.workshops.new"]

        before :require_organizer!

        def handle(request, response)
          case save.call(request.params.to_h)
          in Success(workshop)
            response.redirect_to "/workshops/#{workshop.id}", status: 303
          in Failure[:invalid, errors]
            response.status = 422
            response.render(form, values: {}, errors:)
          end
        end
      end
    end
  end
end

# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class Show < Desk::Action
        include Deps["repos.workshop_repo"]

        def handle(request, response)
          response[:workshop] = workshop_repo.find(request.params[:id]) or raise NotFound
          response[:error] = nil
        end
      end
    end
  end
end

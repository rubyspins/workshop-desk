# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class Poster < Desk::Action
        include Deps["repos.workshop_repo", "settings"]

        def handle(request, response)
          workshop = workshop_repo.find(request.params[:id])
          raise NotFound unless workshop&.poster

          response.headers["Cache-Control"] = "public, max-age=3600"
          response.unsafe_send_file File.expand_path(File.join(settings.storage_dir, "posters", workshop.poster))
        end
      end
    end
  end
end

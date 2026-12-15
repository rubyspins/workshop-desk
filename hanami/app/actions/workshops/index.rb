# frozen_string_literal: true

module Desk
  module Actions
    module Workshops
      class Index < Desk::Action
        include Deps["repos.workshop_repo"]

        params do
          optional(:q).maybe(:string)
          optional(:page).maybe(:integer)
        end

        def handle(request, response)
          q = request.params[:q].to_s.strip
          number = [request.params[:page].to_i, 1].max
          page = workshop_repo.page(query: q, number:)
          response[:workshops] = page[:workshops]
          response[:q] = q
          response[:prev_page] = number > 1 ? number - 1 : nil
          response[:next_page] = page[:more] ? number + 1 : nil
        end
      end
    end
  end
end

# frozen_string_literal: true

require "rack/utils"

module Desk
  module Views
    module Workshops
      class Index < Desk::View
        expose :workshops, decorate: true
        expose :q, :prev_page, :next_page
        expose(:prev_href) { |q, prev_page| prev_page && "/workshops?#{Rack::Utils.build_query("q" => q, "page" => prev_page)}" }
        expose(:next_href) { |q, next_page| next_page && "/workshops?#{Rack::Utils.build_query("q" => q, "page" => next_page)}" }
      end
    end
  end
end

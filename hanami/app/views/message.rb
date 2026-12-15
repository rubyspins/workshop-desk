# frozen_string_literal: true

module Desk
  module Views
    # A heading and one sentence: 403, 404 and other short answers.
    class Message < Desk::View
      expose :heading, :text
    end
  end
end

# auto_register: false
# frozen_string_literal: true

module Desk
  module Views
    module Helpers
      def human_time(time) = time.utc.strftime("%Y-%m-%d %H:%M UTC")
    end
  end
end

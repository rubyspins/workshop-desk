# frozen_string_literal: true

module Desk
  module Relations
    class Bookings < Desk::DB::Relation
      schema :bookings, infer: true do
        associations do
          belongs_to :workshop
          belongs_to :user
          has_one :confirmation
        end
      end
    end
  end
end

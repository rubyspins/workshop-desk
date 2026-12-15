# frozen_string_literal: true

module Desk
  module Relations
    class Users < Desk::DB::Relation
      schema :users, infer: true do
        associations do
          has_many :bookings
        end
      end
    end
  end
end

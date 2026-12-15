# frozen_string_literal: true

module Desk
  module Relations
    class Confirmations < Desk::DB::Relation
      schema :confirmations, infer: true do
        associations do
          belongs_to :booking
        end
      end
    end
  end
end

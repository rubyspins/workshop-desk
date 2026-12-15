# frozen_string_literal: true

module Desk
  module Relations
    class Workshops < Desk::DB::Relation
      schema :workshops, infer: true do
        associations do
          has_many :bookings
        end
      end

      # Case-insensitive title search; LIKE wildcards in the query are matched literally.
      def search(query)
        return self if query.to_s.empty?

        pattern = "%#{query.gsub(/[\\%_]/) { |c| "\\#{c}" }}%"
        where(Sequel.ilike(:title, pattern))
      end

      # Adds a `booked` column: the number of bookings, counted in the same query.
      def with_booked
        booked = bookings.dataset.unordered.where(workshop_id: Sequel[:workshops][:id]).select { count.function.* }
        select_append { integer::coalesce(booked, 0).as(:booked) }
      end
    end
  end
end

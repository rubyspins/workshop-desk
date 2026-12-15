# frozen_string_literal: true

module Desk
  module Repos
    class WorkshopRepo < Desk::DB::Repo
      PER_PAGE = 10

      # One page of the list, each with its booked count; `more` says whether a next page exists.
      def page(query:, number:)
        rows = workshops.search(query).with_booked.order(:starts_at, :id)
          .limit(PER_PAGE + 1).offset((number - 1) * PER_PAGE).to_a
        {workshops: rows.first(PER_PAGE), more: rows.size > PER_PAGE}
      end

      def find(id) = workshops.with_booked.by_pk(id).one

      def create(attributes)
        now = Time.now.utc
        workshops.command(:create).call(attributes.merge(created_at: now, updated_at: now))
      end

      def update(id, attributes)
        workshops.by_pk(id).command(:update).call(attributes.merge(updated_at: Time.now.utc))
      end

      def cancel(id) = update(id, canceled_at: Time.now.utc)
    end
  end
end

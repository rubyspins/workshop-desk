class Booking < ApplicationRecord
  class Refused < StandardError
    attr_reader :code, :status

    def initialize(code, status)
      super(code)
      @code = code
      @status = status
    end
  end

  MESSAGES = {
    "sold_out" => "Sorry, this workshop is full: no seats left.",
    "already_booked" => "You have already booked this workshop.",
    "not_bookable" => "This workshop can no longer be booked."
  }.freeze

  belongs_to :workshop
  belongs_to :user
  has_one :confirmation, dependent: :destroy

  after_create :create_confirmation!
  after_create_commit -> { DeliverConfirmationJob.perform_later(confirmation) }
  after_commit -> { SeatsChannel.changed(workshop) }, on: [:create, :destroy]

  # Rails runs SQLite transactions as BEGIN IMMEDIATE, so the capacity check and the
  # insert hold the write lock together; the unique index backs the duplicate check.
  def self.book!(workshop, user)
    transaction do
      workshop.reload
      raise Refused.new("not_bookable", 422) unless workshop.bookable?
      raise Refused.new("already_booked", 409) if exists?(workshop: workshop, user: user)
      raise Refused.new("sold_out", 409) if workshop.bookings.count >= workshop.capacity
      create!(workshop: workshop, user: user)
    end
  rescue ActiveRecord::RecordNotUnique
    raise Refused.new("already_booked", 409)
  end
end

class Confirmation < ApplicationRecord
  belongs_to :booking

  scope :pending, -> { where(status: "pending") }

  def sent? = status == "sent"
end

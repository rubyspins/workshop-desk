class User < ApplicationRecord
  has_secure_password
  has_many :sessions, dependent: :destroy
  has_many :bookings, dependent: :destroy

  enum :role, {member: "member", organizer: "organizer"}, default: :member

  normalizes :email, with: ->(e) { e.strip.downcase }
end

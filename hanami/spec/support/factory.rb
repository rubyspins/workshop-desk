# frozen_string_literal: true

require "bcrypt"

# Small data builders over the app's relations, for `:db` examples.
module Factory
  DIGEST = BCrypt::Password.create("password", cost: BCrypt::Engine::MIN_COST)

  def relation(name) = Hanami.app["relations.#{name}"]

  def create_user(role: "member", email: "#{role}-#{SecureRandom.hex(3)}@example.test")
    row = relation(:users).command(:create).call(email:, name: role.capitalize, role:, password_digest: DIGEST)
    Hanami.app["repos.user_repo"].find(row[:id])
  end

  def create_workshop(title: "Kifu Reading", capacity: 2, starts_at: Time.now.utc + 86_400, **extra)
    now = Time.now.utc
    row = relation(:workshops).command(:create).call(title:, capacity:, starts_at:, created_at: now, updated_at: now, **extra)
    Hanami.app["repos.workshop_repo"].find(row[:id])
  end

  def sign_in(user)
    post "/login", email: user.email, password: "password"
    expect(last_response.status).to eq(303)
  end
end

RSpec.configure do |config|
  config.include Factory
  config.define_derived_metadata(type: :request) { |metadata| metadata[:db] = true }
end

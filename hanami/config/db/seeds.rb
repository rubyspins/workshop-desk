# frozen_string_literal: true

# `hanami db seed` (and `hanami db prepare` on a new database) loads the shared demo data with
# its fixed ids. Demo data only.
require "json"
require "bcrypt"

seed = JSON.parse(File.read(Hanami.app["settings"].seed_path, encoding: "UTF-8"))
rom = Hanami.app["db.rom"]
users, workshops, bookings, confirmations =
  %i[users workshops bookings confirmations].map { |name| rom.relations[name] }

now = Time.now.utc
base = Time.utc(now.year, now.month, now.day, 10)
digest = BCrypt::Password.create(seed.fetch("password"))

users.transaction do
  seed["users"].each do |u|
    users.insert(id: u["id"], email: u["email"], name: u["name"], role: u["role"], password_digest: digest)
  end
  seed["workshops"].each do |w|
    sign, days = w["starts_at"].match(/\A([+-])(\d+)d\z/).captures
    starts_at = base + (sign == "+" ? 1 : -1) * Integer(days) * 86_400
    workshops.insert(id: w["id"], title: w["title"], capacity: w["capacity"], starts_at: starts_at,
                     created_at: now, updated_at: now)
  end
  seed["bookings"].each do |b|
    bookings.insert(id: b["id"], workshop_id: b["workshop_id"], user_id: b["user_id"], created_at: now)
    confirmations.insert(booking_id: b["id"], status: "sent", attempts: 1, sent_at: now, created_at: now)
  end
end

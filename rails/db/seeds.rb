# Demo data only: the shared seed in contract/seed.json, with fixed ids.
seed = JSON.parse(File.read(ENV.fetch("SEED_PATH", Rails.root.join("../contract/seed.json").to_s), encoding: "UTF-8"))
today = Time.utc(Time.now.utc.year, Time.now.utc.month, Time.now.utc.day, 10)
offset = ->(spec) { sign, days = spec.match(/\A([+-])(\d+)d\z/).captures; today + (sign == "+" ? 1 : -1) * days.to_i.days }

ActiveRecord::Base.transaction do
  seed["users"].each { |u| User.create!(u.slice("id", "email", "name", "role").merge(password: seed["password"])) }
  seed["workshops"].each { |w| Workshop.insert!({id: w["id"], title: w["title"], starts_at: offset.(w["starts_at"]), capacity: w["capacity"]}) }
  seed["bookings"].each do |b|
    Booking.insert!(b.slice("id", "workshop_id", "user_id"))
    Confirmation.insert!({booking_id: b["id"], status: "sent", attempts: 1, sent_at: Time.current})
  end
end

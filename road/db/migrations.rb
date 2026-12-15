# A native binary has no directory to read: every migration file is required here, by a
# literal path, in order.
require_relative "migrations/001_create_users"
require_relative "migrations/002_create_workshops"
require_relative "migrations/003_create_bookings"
require_relative "migrations/004_create_confirmations"
require_relative "migrations/005_add_room_to_workshops"

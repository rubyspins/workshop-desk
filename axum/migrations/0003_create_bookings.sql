CREATE TABLE bookings (
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  workshop_id INTEGER NOT NULL REFERENCES workshops (id) ON DELETE CASCADE,
  user_id INTEGER NOT NULL REFERENCES users (id) ON DELETE CASCADE,
  created_at TEXT NOT NULL
);
CREATE UNIQUE INDEX bookings_workshop_id_user_id_index ON bookings (workshop_id, user_id);
CREATE INDEX bookings_user_id_index ON bookings (user_id);

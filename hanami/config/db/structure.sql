CREATE TABLE `schema_migrations`(`filename` varchar(255) NOT NULL PRIMARY KEY);
CREATE TABLE `users`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `email` varchar(255) NOT NULL UNIQUE,
  `name` varchar(255) NOT NULL,
  `password_digest` varchar(255) NOT NULL,
  `role` varchar(255) DEFAULT('member') NOT NULL
);
CREATE TABLE `workshops`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `title` varchar(255) NOT NULL,
  `starts_at` timestamp NOT NULL,
  `capacity` integer NOT NULL,
  `canceled_at` timestamp,
  `poster` varchar(255),
  `created_at` timestamp NOT NULL,
  `updated_at` timestamp NOT NULL,
  `room` varchar(255)
);
CREATE INDEX `workshops_starts_at_index` ON `workshops`(`starts_at`);
CREATE TABLE `bookings`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `workshop_id` integer NOT NULL REFERENCES `workshops` ON DELETE CASCADE,
  `user_id` integer NOT NULL REFERENCES `users` ON DELETE CASCADE,
  `created_at` timestamp NOT NULL
);
CREATE UNIQUE INDEX `bookings_workshop_id_user_id_index` ON `bookings`(
  `workshop_id`,
  `user_id`
);
CREATE INDEX `bookings_user_id_index` ON `bookings`(`user_id`);
CREATE TABLE `confirmations`(
  `id` integer NOT NULL PRIMARY KEY AUTOINCREMENT,
  `booking_id` integer NOT NULL UNIQUE REFERENCES `bookings` ON DELETE CASCADE,
  `status` varchar(255) DEFAULT('pending') NOT NULL,
  `attempts` integer DEFAULT(0) NOT NULL,
  `last_error` varchar(255),
  `sent_at` timestamp,
  `created_at` timestamp NOT NULL
);
CREATE INDEX `confirmations_status_index` ON `confirmations`(`status`);
INSERT INTO schema_migrations (filename) VALUES
('20261213095257_create_users.rb'),
('20261213095257_create_workshops.rb'),
('20261213095258_create_bookings.rb'),
('20261213095258_create_confirmations.rb'),
('20261213095503_add_room_to_workshops.rb');

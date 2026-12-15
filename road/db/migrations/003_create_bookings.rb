# create_bookings: write the change below. The app applies it once, the next time its migrate
# command runs (bundle exec ruby server.rb migrate, or the binary's migrate). Never edit a
# migration that has run: add another. The operations: spin-off's docs/migrations.md.
Spinoff.migration(3) do |schema|
  schema.create_table(:bookings) do |t|
    t.primary_key :id
    t.foreign_key :workshop_id, :workshops, null: false, on_delete: :cascade
    t.foreign_key :user_id, :users, null: false, on_delete: :cascade
    t.datetime :created_at, null: false
    t.index [:workshop_id, :user_id], unique: true
    t.index :user_id
  end
end

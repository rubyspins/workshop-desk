# create_confirmations: write the change below. The app applies it once, the next time its migrate
# command runs (bundle exec ruby server.rb migrate, or the binary's migrate). Never edit a
# migration that has run: add another. The operations: spin-off's docs/migrations.md.
Spinoff.migration(4) do |schema|
  schema.create_table(:confirmations) do |t|
    t.primary_key :id
    t.foreign_key :booking_id, :bookings, null: false, unique: true, on_delete: :cascade
    t.string :status, null: false, default: "pending"
    t.integer :attempts, null: false, default: 0
    t.string :last_error
    t.datetime :sent_at
    t.datetime :created_at, null: false
    t.index :status
  end
end

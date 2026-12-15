# create_workshops: write the change below. The app applies it once, the next time its migrate
# command runs (bundle exec ruby server.rb migrate, or the binary's migrate). Never edit a
# migration that has run: add another. The operations: spin-off's docs/migrations.md.
Spinoff.migration(2) do |schema|
  schema.create_table(:workshops) do |t|
    t.primary_key :id
    t.string :title, null: false
    t.datetime :starts_at, null: false
    t.integer :capacity, null: false
    t.datetime :canceled_at
    t.string :poster
    t.datetime :created_at, null: false
    t.datetime :updated_at, null: false
    t.index :starts_at
  end
end

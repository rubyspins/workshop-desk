# add_room_to_workshops: write the change below. The app applies it once, the next time its migrate
# command runs (bundle exec ruby server.rb migrate, or the binary's migrate). Never edit a
# migration that has run: add another. The operations: spin-off's docs/migrations.md.
Spinoff.migration(5) do |schema|
  schema.add_column(:workshops, :room, :string)
end

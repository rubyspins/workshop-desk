# create_users: write the change below. The app applies it once, the next time its migrate
# command runs (bundle exec ruby server.rb migrate, or the binary's migrate). Never edit a
# migration that has run: add another. The operations: spin-off's docs/migrations.md.
Spinoff.migration(1) do |schema|
  schema.create_table(:users) do |t|
    t.primary_key :id
    t.string :email, null: false, unique: true
    t.string :name, null: false
    t.string :password_digest, null: false
    t.string :role, null: false, default: "member"
  end
end

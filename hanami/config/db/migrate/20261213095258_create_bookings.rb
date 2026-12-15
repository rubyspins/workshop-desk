# frozen_string_literal: true

ROM::SQL.migration do
  change do
    create_table :bookings do
      primary_key :id
      foreign_key :workshop_id, :workshops, null: false, on_delete: :cascade
      foreign_key :user_id, :users, null: false, on_delete: :cascade
      column :created_at, DateTime, null: false
      index [:workshop_id, :user_id], unique: true
      index :user_id
    end
  end
end

# frozen_string_literal: true

ROM::SQL.migration do
  change do
    create_table :confirmations do
      primary_key :id
      foreign_key :booking_id, :bookings, null: false, unique: true, on_delete: :cascade
      column :status, String, null: false, default: "pending"
      column :attempts, Integer, null: false, default: 0
      column :last_error, String
      column :sent_at, DateTime
      column :created_at, DateTime, null: false
      index :status
    end
  end
end

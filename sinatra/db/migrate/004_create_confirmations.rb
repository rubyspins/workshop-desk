Sequel.migration do
  change do
    create_table(:confirmations) do
      primary_key :id
      foreign_key :booking_id, :bookings, null: false, unique: true, on_delete: :cascade
      String :status, null: false, default: "pending"
      Integer :attempts, null: false, default: 0
      String :last_error
      DateTime :sent_at
      DateTime :created_at, null: false
      index :status
    end
  end
end

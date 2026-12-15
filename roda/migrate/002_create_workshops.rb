Sequel.migration do
  change do
    create_table(:workshops) do
      primary_key :id
      String :title, null: false
      DateTime :starts_at, null: false
      Integer :capacity, null: false
      DateTime :canceled_at
      String :poster
      DateTime :created_at, null: false
      DateTime :updated_at, null: false
      index :starts_at
    end
  end
end

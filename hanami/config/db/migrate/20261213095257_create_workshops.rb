# frozen_string_literal: true

ROM::SQL.migration do
  change do
    create_table :workshops do
      primary_key :id
      column :title, String, null: false
      column :starts_at, DateTime, null: false
      column :capacity, Integer, null: false
      column :canceled_at, DateTime
      column :poster, String
      column :created_at, DateTime, null: false
      column :updated_at, DateTime, null: false
      index :starts_at
    end
  end
end

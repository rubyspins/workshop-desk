# frozen_string_literal: true

ROM::SQL.migration do
  change do
    add_column :workshops, :room, String
  end
end

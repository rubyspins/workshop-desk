Sequel.migration do
  change do
    add_column :workshops, :room, String
  end
end

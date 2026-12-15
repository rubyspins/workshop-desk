class AddRoomToWorkshops < ActiveRecord::Migration[8.1]
  def change
    add_column :workshops, :room, :string
  end
end

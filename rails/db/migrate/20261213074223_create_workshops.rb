class CreateWorkshops < ActiveRecord::Migration[8.1]
  def change
    create_table :workshops do |t|
      t.string :title, null: false
      t.datetime :starts_at, null: false
      t.integer :capacity, null: false
      t.datetime :canceled_at

      t.timestamps
    end
    add_index :workshops, :starts_at
  end
end

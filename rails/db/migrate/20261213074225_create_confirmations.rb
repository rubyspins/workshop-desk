class CreateConfirmations < ActiveRecord::Migration[8.1]
  def change
    create_table :confirmations do |t|
      t.references :booking, null: false, foreign_key: {on_delete: :cascade}, index: {unique: true}
      t.string :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.string :last_error
      t.datetime :sent_at

      t.timestamps
    end
    add_index :confirmations, :status
  end
end

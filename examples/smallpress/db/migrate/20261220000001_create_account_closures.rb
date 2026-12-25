class CreateAccountClosures < ActiveRecord::Migration[8.1]
  def change
    add_column :customers, :closed_at, :datetime

    create_table :account_closures do |t|
      t.references :customer, null: false, foreign_key: true, index: { unique: true }
      Journeys::ActiveRecordHaven.columns(t)
      t.timestamps
    end
  end
end

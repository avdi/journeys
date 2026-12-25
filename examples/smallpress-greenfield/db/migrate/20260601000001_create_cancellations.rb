class CreateCancellations < ActiveRecord::Migration[8.1]
  def change
    create_table :cancellations do |t|
      t.references :order, null: false, foreign_key: true, index: { unique: true }
      Journeys::ActiveRecordHaven.columns(t)
      t.timestamps
    end
  end
end

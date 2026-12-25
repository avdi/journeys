class CreateStatusEvents < ActiveRecord::Migration[8.1]
  def change
    create_table :status_events do |t|
      t.references :order, null: false, foreign_key: true
      t.string :journey, null: false
      t.string :event, null: false
      t.string :stage
      t.string :reason
      t.datetime :created_at, null: false
    end
  end
end

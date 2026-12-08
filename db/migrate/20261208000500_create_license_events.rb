# 授权事件（只追加）。
class CreateLicenseEvents < ActiveRecord::Migration[7.2]
  def change
    create_table :license_events do |t|
      t.references :license, null: false, foreign_key: true
      t.references :actor, foreign_key: { to_table: :admins }
      t.string :kind, null: false, limit: 30
      t.string :note, limit: 500
      t.json :metadata
      t.timestamps
    end

    add_index :license_events, [:license_id, :created_at]
    add_index :license_events, :kind
  end
end

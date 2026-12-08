# 授权被哪些机器用过（轻量激活记录，不参与判定）。
class CreateLicenseActivations < ActiveRecord::Migration[7.2]
  def change
    create_table :license_activations do |t|
      t.references :license, null: false, foreign_key: true
      t.string :fingerprint, null: false, limit: 64
      t.string :ip, limit: 45
      t.string :user_agent, limit: 255
      t.integer :hits, null: false, default: 0
      t.datetime :first_seen_at
      t.datetime :last_seen_at
      t.timestamps
    end

    add_index :license_activations, [:license_id, :fingerprint], unique: true
  end
end

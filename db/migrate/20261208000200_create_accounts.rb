# 客户 / 租户。
class CreateAccounts < ActiveRecord::Migration[7.2]
  def change
    create_table :accounts do |t|
      t.string :name, null: false, limit: 120
      t.string :email, null: false, limit: 190
      t.string :company, limit: 120
      t.string :status, null: false, default: "active", limit: 20
      t.string :note, limit: 500
      t.timestamps
    end

    add_index :accounts, :email, unique: true
    add_index :accounts, :status
  end
end

# 管理员。只有一张表，够用就好。
class CreateAdmins < ActiveRecord::Migration[7.2]
  def change
    create_table :admins do |t|
      t.string :email, null: false, limit: 190
      t.string :name, limit: 80
      t.string :password_digest, null: false
      t.datetime :last_sign_in_at
      t.datetime :disabled_at
      t.timestamps
    end

    add_index :admins, :email, unique: true
  end
end

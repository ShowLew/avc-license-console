# 套餐。功能位用 json 列存（MySQL 5.7 原生支持）。
class CreatePlans < ActiveRecord::Migration[7.2]
  def change
    create_table :plans do |t|
      t.string :code, null: false, limit: 40
      t.string :name, null: false, limit: 80
      t.json :features, null: false
      t.integer :max_concurrent, null: false, default: 1
      t.integer :max_shots, null: false, default: 20
      t.integer :duration_days, null: false, default: 365
      t.integer :credits, null: false, default: 0
      t.integer :position, null: false, default: 0
      t.boolean :active, null: false, default: true
      t.timestamps
    end

    add_index :plans, :code, unique: true
  end
end

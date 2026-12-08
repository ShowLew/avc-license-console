# 授权码。
#
# 几个列值得解释：
#
#   key_digest    sha256(大写授权码)，唯一。库里没有明文码。
#   key_hint      "…A1B2" 这样的尾号，给后台人看（不然列表里全是雪花）。
#   jti           令牌 id，撤销/换发时能对上「这枚令牌属于哪次签发」。
#   features_override  逐项覆盖套餐的功能位；空 {} 表示全按套餐。
#
# 索引都按 utf8mb4 的实际字节数给了长度：MySQL 5.7 在 InnoDB 上对单列索引有
# 767 字节限制（除非开 DYNAMIC + large_prefix），190 * 4 < 767，最稳。
class CreateLicenses < ActiveRecord::Migration[7.2]
  def change
    create_table :licenses do |t|
      t.references :account, null: false, foreign_key: true
      t.references :plan, null: false, foreign_key: true

      t.string :key_digest, null: false, limit: 64
      t.string :key_hint, limit: 12
      t.string :jti, null: false, limit: 64
      t.string :status, null: false, default: "active", limit: 20

      t.json :features_override

      t.integer :max_concurrent
      t.integer :max_shots
      t.integer :credits_remaining, null: false, default: 0

      t.datetime :starts_at
      t.datetime :expires_at, null: false
      t.datetime :revoked_at
      t.string :revoke_reason, limit: 200

      t.datetime :last_verified_at
      t.integer :verify_count, null: false, default: 0

      t.string :notes, limit: 500

      t.timestamps
    end

    add_index :licenses, :key_digest, unique: true
    add_index :licenses, :jti, unique: true
    add_index :licenses, :status
    add_index :licenses, :expires_at
  end
end

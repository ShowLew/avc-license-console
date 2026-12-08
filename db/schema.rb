# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[7.2].define(version: 2026_12_08_000600) do
  create_table "accounts", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "name", limit: 120, null: false
    t.string "email", limit: 190, null: false
    t.string "company", limit: 120
    t.string "status", limit: 20, default: "active", null: false
    t.string "note", limit: 500
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_accounts_on_email", unique: true
    t.index ["status"], name: "index_accounts_on_status"
  end

  create_table "admins", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "email", limit: 190, null: false
    t.string "name", limit: 80
    t.string "password_digest", null: false
    t.datetime "last_sign_in_at"
    t.datetime "disabled_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["email"], name: "index_admins_on_email", unique: true
  end

  create_table "license_activations", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "license_id", null: false
    t.string "fingerprint", limit: 64, null: false
    t.string "ip", limit: 45
    t.string "user_agent"
    t.integer "hits", default: 0, null: false
    t.datetime "first_seen_at"
    t.datetime "last_seen_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["license_id", "fingerprint"], name: "index_license_activations_on_license_id_and_fingerprint", unique: true
    t.index ["license_id"], name: "index_license_activations_on_license_id"
  end

  create_table "license_events", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "license_id", null: false
    t.bigint "actor_id"
    t.string "kind", limit: 30, null: false
    t.string "note", limit: 500
    t.json "metadata"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["actor_id"], name: "index_license_events_on_actor_id"
    t.index ["kind"], name: "index_license_events_on_kind"
    t.index ["license_id", "created_at"], name: "index_license_events_on_license_id_and_created_at"
    t.index ["license_id"], name: "index_license_events_on_license_id"
  end

  create_table "licenses", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.bigint "plan_id", null: false
    t.string "key_digest", limit: 64, null: false
    t.string "key_hint", limit: 12
    t.string "jti", limit: 64, null: false
    t.string "status", limit: 20, default: "active", null: false
    t.json "features_override"
    t.integer "max_concurrent"
    t.integer "max_shots"
    t.integer "credits_remaining", default: 0, null: false
    t.datetime "starts_at"
    t.datetime "expires_at", null: false
    t.datetime "revoked_at"
    t.string "revoke_reason", limit: 200
    t.datetime "last_verified_at"
    t.integer "verify_count", default: 0, null: false
    t.string "notes", limit: 500
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["account_id"], name: "index_licenses_on_account_id"
    t.index ["expires_at"], name: "index_licenses_on_expires_at"
    t.index ["jti"], name: "index_licenses_on_jti", unique: true
    t.index ["key_digest"], name: "index_licenses_on_key_digest", unique: true
    t.index ["plan_id"], name: "index_licenses_on_plan_id"
    t.index ["status"], name: "index_licenses_on_status"
  end

  create_table "plans", charset: "utf8mb4", collation: "utf8mb4_unicode_ci", force: :cascade do |t|
    t.string "code", limit: 40, null: false
    t.string "name", limit: 80, null: false
    t.json "features", null: false
    t.integer "max_concurrent", default: 1, null: false
    t.integer "max_shots", default: 20, null: false
    t.integer "duration_days", default: 365, null: false
    t.integer "credits", default: 0, null: false
    t.integer "position", default: 0, null: false
    t.boolean "active", default: true, null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index ["code"], name: "index_plans_on_code", unique: true
  end

  add_foreign_key "license_activations", "licenses"
  add_foreign_key "license_events", "admins", column: "actor_id"
  add_foreign_key "license_events", "licenses"
  add_foreign_key "licenses", "accounts"
  add_foreign_key "licenses", "plans"
end

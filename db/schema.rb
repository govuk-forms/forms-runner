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

ActiveRecord::Schema[8.1].define(version: 2026_12_21_140039) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "deliveries", force: :cascade do |t|
    t.datetime "batch_begin_at"
    t.datetime "created_at", null: false
    t.datetime "delivered_at"
    t.string "delivery_method"
    t.string "delivery_reference"
    t.string "delivery_schedule", default: "immediate", null: false, comment: "Either 'immediate' if the delivery is for a single submission or a value representing the schedule for sending multiple submissions."
    t.datetime "failed_at"
    t.jsonb "failure_details"
    t.string "failure_reason"
    t.string "formats", array: true
    t.datetime "last_attempt_at"
    t.datetime "updated_at", null: false
    t.text "submission_email"
    t.string "s3_bucket_aws_account_id"
    t.string "s3_bucket_name"
    t.string "s3_bucket_region"
    t.string "webhook_url"
    t.index ["delivery_reference"], name: "index_deliveries_on_delivery_reference", unique: true
  end

  create_table "incomplete_submissions", force: :cascade do |t|
    t.string "user_id", null: false, comment: "The 'sub' identifier from GOV.UK One Login"
    t.integer "form_id", null: false
    t.integer "form_version"
    t.jsonb "answers"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.string "locale", default: "en", null: false, comment: "The language used to complete the form in ISO 2 letter format. Normally either 'en' or 'cy'"
    t.string "mode"
    t.string "submission_uuid"
    t.string "email_hash", comment: "HMAC-SHA256 of the user's GOV.UK One Login email address, used to find their incomplete submissions"
    t.index ["email_hash"], name: "index_incomplete_submissions_on_email_hash"
    t.index ["submission_uuid"], name: "index_incomplete_submissions_on_submission_uuid", unique: true
    t.index ["user_id", "form_id", "mode"], name: "index_incomplete_submissions_on_user_id_and_form_id_and_mode", unique: true
  end

  create_table "submission_deliveries", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.bigint "delivery_id", null: false
    t.bigint "submission_id", null: false
    t.datetime "updated_at", null: false
    t.index ["delivery_id"], name: "index_submission_deliveries_on_delivery_id"
    t.index ["submission_id"], name: "index_submission_deliveries_on_submission_id"
  end

  create_table "submissions", force: :cascade do |t|
    t.jsonb "answers"
    t.datetime "created_at", null: false
    t.jsonb "form_document"
    t.integer "form_id"
    t.integer "form_version"
    t.string "mode"
    t.string "reference"
    t.string "submission_locale", default: "en", null: false, comment: "The language the form was submitted in ISO 2 letter format. Normally either 'en' or 'cy'"
    t.datetime "updated_at", null: false
    t.jsonb "welsh_form_document"
    t.string "submission_uuid"
    t.index ["created_at", "form_id", "mode"], name: "index_submissions_on_created_at_and_form_id_and_mode"
    # TODO: change this to a full index after 2027-01-05
    t.index ["reference"], name: "index_submissions_on_reference", unique: true, where: "(created_at > '2026-12-06 20:00:00'::timestamp without time zone)"
    t.index ["submission_uuid"], name: "index_submissions_on_submission_uuid", unique: true
  end

  add_foreign_key "submission_deliveries", "deliveries"
  add_foreign_key "submission_deliveries", "submissions"
end

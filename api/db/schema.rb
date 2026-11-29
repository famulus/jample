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

ActiveRecord::Schema[8.1].define(version: 2026_11_29_233000) do
  create_table "auditions", id: :string, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.integer "start_onset_index"
    t.string "start_onset_time"
    t.integer "stop_onset_index"
    t.string "stop_onset_time"
    t.string "track_id"
    t.datetime "updated_at", null: false
    t.string "voice_id"
    t.integer "voiced_count"
  end

  create_table "current_patches", id: :string, force: :cascade do |t|
    t.integer "patch_index"
    t.string "patch_set_id"
    t.string "subset_search_string"
  end

  create_table "filter_history", id: :string, force: :cascade do |t|
  end

  create_table "patch_sets", id: :string, force: :cascade do |t|
  end

  create_table "patches", id: :string, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "patch_set_id", null: false
    t.datetime "updated_at", null: false
    t.index ["patch_set_id", "created_at"], name: "index_patches_on_patch_set_id_and_created_at"
    t.index ["patch_set_id"], name: "index_patches_on_patch_set_id"
  end

  create_table "tracks", id: :string, force: :cascade do |t|
    t.string "album"
    t.string "artist"
    t.decimal "bpm", precision: 5, scale: 1
    t.json "beat_times"
    t.string "comments"
    t.datetime "created_at", null: false
    t.string "file_contents_hash"
    t.string "genre_s"
    t.string "mp3_data_string"
    t.json "mp3_tag", default: {}, null: false
    t.integer "onset_count"
    t.json "onset_times", default: []
    t.string "path_and_file"
    t.string "path_and_file_old"
    t.float "tempo_confidence"
    t.string "title"
    t.boolean "track_missing"
    t.string "tracknum"
    t.datetime "updated_at", null: false
    t.string "year"
    t.string "youtube_url"
    t.datetime "deleted_at"
    t.index ["bpm"], name: "index_tracks_on_bpm"
    t.index ["deleted_at"], name: "index_tracks_on_deleted_at"
    t.index ["file_contents_hash"], name: "index_tracks_on_file_contents_hash"
    t.index ["path_and_file"], name: "index_tracks_on_path_and_file"
    t.index ["track_missing"], name: "index_tracks_on_track_missing"
  end

  create_table "voices", id: :string, force: :cascade do |t|
    t.datetime "created_at", null: false
    t.string "current_audition_id"
    t.string "max_for_live_voice_id"
    t.string "next_audition_id"
    t.string "previous_audition_id"
    t.integer "start_onset_index"
    t.string "start_onset_time"
    t.integer "stop_onset_index"
    t.string "stop_onset_time"
    t.string "track_id"
    t.datetime "updated_at", null: false
    t.integer "voiced_count"
  end

  add_foreign_key "patches", "patch_sets"
end

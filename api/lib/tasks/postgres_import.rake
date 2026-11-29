# Loads a Postgres export made by bin/pg-export (one <table>.jsonl per table) into the current
# environment's SQLite database, keeping every id, then checks the result against the export.
#
#   bin/dc web bin/rails db:import_postgres_export DIR=/path/inside/the/container
#
# The target tables must be empty (a fresh db:prepare). REPLACE=1 empties them first; that
# deletes whatever the SQLite database holds, so only use it to redo an import.
# Repeatable: the export is only read, and Postgres is never touched.
namespace :db do
  desc "Import a bin/pg-export folder (DIR=...) into this environment's SQLite database"
  task import_postgres_export: :environment do
    PostgresImport.new(ENV.fetch("DIR") { abort "Set DIR to the folder bin/pg-export wrote" }).run
  end
end

class PostgresImport
  TABLES = %w[tracks voices auditions current_patches patch_sets patches filter_history].freeze
  BATCH = 250

  def initialize(dir)
    @dir = dir
    abort "No export in #{dir}" unless File.exist?(File.join(dir, "tracks.jsonl"))
  end

  def run
    conn = ActiveRecord::Base.connection
    abort "Refusing: this is not a SQLite database" unless conn.adapter_name == "SQLite"
    puts "Importing #{@dir} into #{ActiveRecord::Base.connection_db_config.database}"

    tables = TABLES.select { |t| File.exist?(file(t)) }
    filled = tables.select { |t| model(t).exists? }
    # A fresh db:prepare runs db/seeds.rb, which adds one empty CurrentPatch. The export has its
    # own, so that one goes.
    if filled == ["current_patches"] && CurrentPatch.count == 1 && CurrentPatch.where(subset_search_string: nil, patch_set_id: nil).count == 1
      CurrentPatch.delete_all
      filled = []
    end
    if filled.any?
      abort "Refusing: #{filled.join(', ')} already have rows (REPLACE=1 empties them first)" unless ENV["REPLACE"] == "1"
      # patches references patch_sets, so empty it first.
      (filled.sort_by { |t| t == "patches" ? 0 : 1 }).each { |t| model(t).delete_all }
    end

    ActiveRecord::Base.transaction do
      # patch_sets before patches, for the foreign key.
      tables.sort_by { |t| t == "patches" ? 1 : 0 }.each { |t| import(t) }
    end
    ok = verify(tables)
    abort "Import finished but the check FAILED (see above)" unless ok
    puts "Import checked: every table matches the export."
  end

  private

  def file(table) = File.join(@dir, "#{table}.jsonl")

  def model(table)
    @models ||= {}
    @models[table] ||= Class.new(ActiveRecord::Base) do
      self.table_name = table
      def self.name = "PostgresImport::Row"
    end
  end

  def rows(table)
    return enum_for(:rows, table) unless block_given?

    File.foreach(file(table)) { |line| yield JSON.parse(line) unless line.strip.empty? }
  end

  def import(table)
    klass = model(table)
    types = klass.columns.to_h { |c| [c.name, klass.type_for_attribute(c.name)] }
    count = 0
    rows(table).each_slice(BATCH) do |batch|
      records = batch.map do |row|
        # hstore came out as text; the export carries it again as JSON in mp3_tag_json.
        row["mp3_tag"] = row.delete("mp3_tag_json") || {} if table == "tracks"
        types.to_h { |name, type| [name, type.cast(row[name])] }
             .tap { |r| r["mp3_tag"] ||= {} if table == "tracks" }
      end
      klass.insert_all!(records, record_timestamps: false)
      count += records.size
    end
    dropped = (rows(table).first&.keys.to_a - types.keys - ["mp3_tag_json"])
    puts "#{table}: #{count} rows" + (dropped.any? ? " (columns not carried over: #{dropped.join(', ')})" : "")
  end

  # Compares each table's ids, and for tracks the onset/beat totals and tempos, with the export.
  def verify(tables)
    ok = true
    check = lambda do |label, expected, actual|
      same = expected == actual
      ok &&= same
      shown = ->(v) { v.is_a?(Array) ? "#{v.size} ids" : v.inspect }
      puts format("  %-28s export %-14s sqlite %-14s %s", label, shown[expected], shown[actual], same ? "ok" : "MISMATCH")
    end

    tables.each do |t|
      check.call("#{t} ids", rows(t).map { |r| r["id"] }.sort, model(t).pluck(:id).sort)
    end

    pg = { onsets: 0, beats: 0, analysed: 0, bpm: 0, bpm_sum: BigDecimal("0"), tags: 0 }
    rows("tracks").each do |r|
      pg[:onsets] += r["onset_times"].to_a.size
      pg[:beats] += r["beat_times"].to_a.size
      pg[:analysed] += 1 unless r["beat_times"].nil?
      pg[:bpm] += 1 unless r["bpm"].nil?
      pg[:bpm_sum] += BigDecimal(r["bpm"].to_s) unless r["bpm"].nil?
      pg[:tags] += r["mp3_tag_json"].to_h.size
    end
    lite = { onsets: 0, beats: 0, analysed: 0, bpm: 0, bpm_sum: BigDecimal("0"), tags: 0 }
    Track.select(:id, :onset_times, :beat_times, :bpm, :mp3_tag).find_each do |t|
      lite[:onsets] += t.onset_times.to_a.size
      lite[:beats] += t.beat_times.to_a.size
      lite[:analysed] += 1 unless t.beat_times.nil?
      lite[:bpm] += 1 unless t.bpm.nil?
      lite[:bpm_sum] += t.bpm unless t.bpm.nil?
      lite[:tags] += t.mp3_tag.to_h.size
    end
    pg.each_key { |k| check.call("tracks #{k}", pg[k], lite[k]) }
    ok
  end
end

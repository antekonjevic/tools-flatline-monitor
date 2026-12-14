# Expected HTTP status for websites, heartbeat checks that servers ping, and
# alerts. All additive: existing websites keep working as before.
class AddHeartbeatsExpectedStatusAndAlerts < ActiveRecord::Migration[8.1]
  def change
    change_table :checks do |t|
      # "website" (Flatline fetches the URL) or "heartbeat" (a server pings Flatline).
      t.string :kind, null: false, default: "website"
      t.integer :expected_status

      # Heartbeats: interval_minutes is the period; grace defaults to the period.
      t.integer :grace_minutes
      t.string :ping_token
      t.string :ping_token_digest
      t.datetime :last_ping_at
      t.datetime :last_ping_request_at

      # Alerts: when the last down alert or reminder went out, and which
      # certificate expiry date has been alerted about.
      t.datetime :alerted_at
      t.datetime :cert_alerted_for
    end
    # checks.url stays NOT NULL (heartbeats store ""): changing that would make
    # SQLite rebuild the table, and the rebuild cascades deletes into
    # check_results, down_periods and daily_summaries.
    add_index :checks, :ping_token_digest, unique: true

    add_column :settings, :last_daily_summary_on, :date

    # One row per message per channel, so a failing channel shows on its own.
    create_table :alerts do |t|
      t.references :check, foreign_key: { on_delete: :nullify }
      t.string :kind, null: false
      t.string :channel, null: false
      t.string :title, null: false
      t.text :body, null: false
      t.string :url
      t.boolean :urgent, null: false, default: false
      t.string :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.string :error
      t.datetime :sent_at
      t.timestamps
    end
    add_index :alerts, :created_at
  end
end

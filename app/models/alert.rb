# A message about a check, sent to one channel (email or ntfy). Each channel
# gets its own row and its own delivery job, so a channel that fails is
# retried and shown in the admin area without holding up the others.
#
# Alerts go out when a check goes down, when it comes back up, when a
# certificate first gets close to expiring, as reminders while a check stays
# down (optional), as a daily summary (optional) and as a test.
class Alert < ApplicationRecord
  CHANNELS = %w[email ntfy].freeze
  KINDS = %w[down up reminder certificate summary test].freeze
  STATUSES = %w[pending sent failed].freeze

  belongs_to :check, optional: true

  validates :channel, inclusion: { in: CHANNELS }
  validates :kind, inclusion: { in: KINDS }
  validates :status, inclusion: { in: STATUSES }

  scope :recent_first, -> { order(created_at: :desc, id: :desc) }
  scope :failed, -> { where(status: "failed") }

  def self.configured_channels
    CHANNELS.select { |channel| sender_for(channel).configured? }
  end

  def self.sender_for(channel)
    { "email" => AlertChannel::Email, "ntfy" => AlertChannel::Ntfy }.fetch(channel)
  end

  # Queues one message per configured channel. Inside a transaction, the jobs
  # are queued once it commits.
  def self.deliver(kind:, title:, body:, url: nil, urgent: false, check: nil)
    configured_channels.map do |channel|
      create!(kind:, channel:, title:, body:, url:, urgent:, check:).tap do |alert|
        DeliverAlertJob.perform_later(alert)
      end
    end
  end

  def self.notify(check, kind, at: Time.current)
    deliver(kind:, check:, url: Flatline.base_url + Rails.application.routes.url_helpers.check_path(check),
      urgent: kind.in?(%w[down reminder]), **AlertText.for_check(check, kind, at))
  end

  def self.send_test(at = Time.current)
    deliver(kind: "test", url: Flatline.base_url, **AlertText.test(at))
  end

  # While a check stays down, a reminder every FLATLINE_ALERT_REMINDER_HOURS.
  def self.send_reminders(now = Time.current)
    interval = Flatline::Alerts.reminder_interval or return

    Check.active.where(status: "down").find_each do |check|
      check.remind!(now) if (check.alerted_at || check.status_changed_at) <= now - interval
    end
  end

  # Once a day, at FLATLINE_DAILY_SUMMARY_AT or the first time Flatline runs
  # after it. If it doesn't arrive, Flatline itself is in trouble.
  def self.send_daily_summary(now = Time.current)
    hour, minute = Flatline::Alerts.daily_summary_at
    return unless hour

    local = now.in_time_zone
    return if local < local.change(hour:, min: minute)

    today = local.to_date
    claimed = Setting.where(id: Setting.instance.id)
      .where("last_daily_summary_on IS NULL OR last_daily_summary_on < ?", today)
      .update_all(last_daily_summary_on: today) == 1
    deliver(kind: "summary", url: Flatline.base_url, **AlertText.daily_summary(now)) if claimed
  end

  def self.recent_failures(since = 1.day.ago)
    failed.where(updated_at: since..)
  end

  def sent? = status == "sent"
  def failed? = status == "failed"

  def failed!(error)
    update!(status: "failed", error: self.class.describe(error))
  end

  def self.describe(error)
    "#{error.class.name.demodulize}: #{error.message}".truncate(300)
  end
end

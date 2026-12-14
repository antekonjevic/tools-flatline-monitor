# Something Flatline watches. Two kinds:
# - a website: Flatline fetches its URL on an interval
# - a heartbeat: a server pings Flatline (see PingsController); silence, or a
#   failure ping, means down. interval_minutes is its period, and
#   next_check_at is the moment a missing ping counts.
#
# Status rules:
# - "pending" until the first result comes in (for a heartbeat: the first ping)
# - "up" or "warning" straight from the latest successful result
# - "down" once `failure_threshold` checks in a row have failed; the down
#   period starts at the first of those failures. A heartbeat goes down at
#   once: its server already decided, or the silence lasted period + grace.
# - "paused" while the owner has stopped watching it
class Check < ApplicationRecord
  # Fixed for the first version.
  INTERVALS = [ 1, 5, 15, 60 ].freeze
  DEFAULT_INTERVAL = 5
  DEFAULT_FAILURE_THRESHOLD = 2
  TIMEOUT = 30.seconds
  SLOW_RESPONSE = 5.seconds
  CERTIFICATE_WARNING = 14.days
  RECHECK_AFTER = 1.minute
  HISTORY = 6.months
  BAR_DAYS = 90

  # A check is due if it is due within this window, so small delays in the
  # every-minute scheduler don't push it back a whole extra minute.
  SCHEDULE_SLACK = 30.seconds

  # How late a result may arrive and still count the time since the previous
  # one. Longer gaps (Flatline stopped or offline) aren't counted either way.
  GAP_SLACK = 2.minutes

  STATUSES = %w[pending up warning down paused].freeze
  KINDS = %w[website heartbeat].freeze

  # If the scheduler's previous run was longer ago than this, Flatline itself
  # was stopped or stuck, so missing pings may be its own fault.
  RESTARTED_AFTER = 90.seconds

  PING_TOKEN_FORMAT = /\A[A-Za-z0-9_-]{22,100}\z/ # at least 128 bits, URL-safe
  MAX_GRACE_MINUTES = 24 * 60

  has_many :results, class_name: "CheckResult", dependent: :delete_all
  has_many :down_periods, dependent: :delete_all
  has_many :daily_summaries, dependent: :delete_all
  has_many :alerts, dependent: :nullify

  normalizes :name, :group_name, :required_phrase, with: ->(value) { value.strip.presence }
  normalizes :url, with: ->(value) {
    value = value.strip
    value.match?(%r{\A[a-z][a-z0-9+.-]*://}i) || value.empty? ? value : "https://#{value}"
  }

  validates :name, presence: true, length: { maximum: 100 }
  validates :kind, inclusion: { in: KINDS }
  validates :group_name, length: { maximum: 100 }
  validates :interval_minutes, inclusion: { in: INTERVALS, message: "must be 1, 5, 15 or 60 minutes" }
  validates :status, inclusion: { in: STATUSES }

  with_options if: :website? do
    validates :url, presence: true, length: { maximum: 2000 }
    validate :url_must_be_a_website
    validates :required_phrase, length: { maximum: 500 }
    validates :expected_status, numericality: { only_integer: true, in: 100..599, allow_nil: true }
    validates :failure_threshold, numericality: { only_integer: true, in: 1..10 }
  end

  with_options if: :heartbeat? do
    validates :required_phrase, :expected_status, absence: true
    validates :grace_minutes, numericality: { only_integer: true, in: 0..MAX_GRACE_MINUTES, allow_nil: true }
    validates :ping_token, presence: true, format: { with: PING_TOKEN_FORMAT, allow_blank: true }
    validates :ping_token_digest, uniqueness: true
  end

  scope :active, -> { where(paused_at: nil) }
  scope :websites, -> { where(kind: "website") }
  scope :heartbeats, -> { where(kind: "heartbeat") }

  # Websites that are due a check, and heartbeats whose ping is overdue.
  scope :due, ->(now = Time.current) {
    websites.active.where(next_check_at: nil)
      .or(websites.active.where(next_check_at: ..(now + SCHEDULE_SLACK)))
      .or(heartbeats.active.where(next_check_at: ..now))
  }

  before_validation :ensure_ping_token, if: :heartbeat? # and the default grace and empty URL
  before_create { self.status_changed_at ||= Time.current }
  after_create_commit :check_now

  def self.digest_ping_token(token)
    OpenSSL::Digest::SHA256.hexdigest(token.to_s)
  end

  # The heartbeat a ping URL belongs to, or nil.
  def self.find_by_ping_token(token)
    return if token.blank?

    check = heartbeats.find_by(ping_token_digest: digest_ping_token(token))
    check if check && ActiveSupport::SecurityUtils.secure_compare(check.ping_token, token.to_s)
  end

  # After Flatline was stopped, stuck or offline, every heartbeat gets one
  # full period + grace before a missing ping can count against it.
  def self.give_heartbeats_time!(now = Time.current)
    heartbeats.active.where.not(next_check_at: nil).find_each do |check|
      deadline = now + check.ping_window
      check.update_columns(next_check_at: deadline) if check.next_check_at < deadline
    end
  end

  def self.group_names
    where.not(group_name: nil).distinct.order(:group_name).pluck(:group_name)
  end

  # Down first, then by group (websites without one last) and name.
  def self.in_overview_order(checks)
    checks.sort_by do |check|
      [ check.down? ? 0 : 1, check.group_name ? 0 : 1, check.group_name.to_s.downcase, check.name.downcase ]
    end
  end

  STATUSES.each do |name|
    define_method(:"#{name}?") { status == name }
  end

  KINDS.each do |name|
    define_method(:"#{name}?") { kind == name }
  end

  def interval
    interval_minutes.minutes
  end

  # Heartbeats: extra time after the period before a missing ping counts.
  def grace
    (grace_minutes || interval_minutes).minutes
  end

  def ping_window
    interval + grace
  end

  def regenerate_ping_token!
    update!(ping_token: self.class.generate_ping_token)
  end

  def self.generate_ping_token
    SecureRandom.urlsafe_base64(24) # 192 bits
  end

  def ping_token=(token)
    super
    self.ping_token_digest = token.presence && self.class.digest_ping_token(token)
  end

  def host_and_path
    return if url.blank?

    uri = URI(url)
    path = uri.path == "/" ? "" : uri.path
    "#{uri.host}#{path}"
  rescue URI::Error
    url
  end

  # Checks it straight away, then on its interval. A heartbeat waits for its
  # first ping instead.
  def check_now
    return if paused? || heartbeat?

    update_column(:next_check_at, Time.current + interval)
    RunCheckJob.perform_later(self)
  end

  # After settings are saved: check straight away if what's being checked
  # changed, or bring the next check forward when the interval got shorter.
  def reschedule_after_edit
    return if paused?

    if heartbeat?
      if last_ping_at && !down? && (saved_change_to_interval_minutes? || saved_change_to_grace_minutes?)
        update_column(:next_check_at, [ last_ping_at + ping_window, Time.current + RECHECK_AFTER ].max)
      end
    elsif saved_change_to_url? || saved_change_to_required_phrase? || saved_change_to_expected_status?
      check_now
    elsif saved_change_to_interval_minutes? && next_check_at && next_check_at > Time.current + interval
      update_column(:next_check_at, Time.current + interval)
    end
  end

  def pause!(at = Time.current)
    return if paused?

    transaction do
      close_down_period!(at) if down?
      update!(paused_at: at, status: "paused", status_changed_at: at,
        consecutive_failures: 0, failing_since: nil, accounted_until: nil)
    end
  end

  def resume!(at = Time.current)
    return unless paused?

    # A heartbeat that has pinged before must ping again within its window;
    # a new one stays pending until its first ping.
    update!(paused_at: nil, status: "pending", status_changed_at: at,
      next_check_at: (at + ping_window if heartbeat? && last_ping_at))
    check_now
  end

  # Runs the check and records what it finds. Failures only count when
  # Flatline can reach the internet itself (see Connectivity).
  def run!(at = Time.current)
    return record_missing_ping!(at) if heartbeat?

    result = Probe.new(url:, required_phrase:, expected_status:).call

    if result.down? && !Connectivity.online?
      Setting.mark_offline!(at)
      update_columns(next_check_at: at + RECHECK_AFTER, accounted_until: nil) unless reload.paused?
      return :ignored
    end

    Setting.mark_online!
    record!(result, at)
  end

  # A ping from the heartbeat's server: all is well, or (with a message)
  # something is wrong.
  def ping!(failure_message = nil, at = Time.current)
    result = Probe::Result.new(outcome: failure_message ? "down" : "up", message: failure_message,
      http_status: nil, response_ms: nil, cert_expires_at: nil)

    transaction do
      outcome = record!(result, at)
      update_columns(last_ping_at: at, next_check_at: at + ping_window) unless outcome == :ignored
      outcome
    end
  end

  # One request a second per heartbeat. Atomic, so parallel requests can't
  # both get through.
  def self.claim_ping_slot(check_id, at = Time.current)
    where(id: check_id)
      .where("last_ping_request_at IS NULL OR last_ping_request_at <= ?", at - 1.second)
      .update_all(last_ping_request_at: at) == 1
  end

  def record!(result, at = Time.current)
    transaction do
      reload
      return :ignored if paused?

      span_start = accounted_until if accounted_until && at - accounted_until <= expected_gap
      reset_failure_streak if span_start.nil? && !down?
      was_down = down?
      previous_status = status

      results.create!(checked_at: at, outcome: result.outcome, message: result.message,
        response_ms: result.response_ms, http_status: result.http_status)

      DailySummary.add_result(self, at, warning: result.warning?)
      DailySummary.add_time(self, span_start, at, :monitored_seconds)
      DailySummary.add_time(self, span_start, at, :down_seconds) if was_down

      if result.down?
        record_failure(result, at, was_down)
      else
        close_down_period!(at) if was_down
        reset_failure_streak
        change_status(result.outcome, at)
      end

      update!(last_checked_at: at, last_message: result.message, last_response_ms: result.response_ms,
        last_http_status: result.http_status, cert_expires_at: result.cert_expires_at, accounted_until: at)
      alert_on_change(previous_status, result, at)
      result.outcome
    end
  end

  def current_down_period
    down_periods.ongoing.order(:started_at).last
  end

  # While a check stays down, a reminder every N hours (see Alert.send_reminders).
  def remind!(at = Time.current)
    update_columns(alerted_at: at)
    Alert.notify(self, "reminder", at:)
  end

  private
    # Called by the scheduler once a heartbeat's ping is overdue, and again
    # every period while the silence lasts, so downtime keeps being counted.
    def record_missing_ping!(at)
      return :ignored unless ping_overdue?(at)

      unless Connectivity.online?
        Setting.mark_offline!(at)
        update_columns(next_check_at: at + RECHECK_AFTER)
        return :ignored
      end

      Setting.mark_online!(at) # if it was offline, this gives every heartbeat time
      return :ignored unless ping_overdue?(at)

      minutes = ((at - (last_ping_at || status_changed_at)) / 60).floor
      result = Probe::Result.new(outcome: "down", message: "No ping for #{minutes} #{"minute".pluralize(minutes)}",
        http_status: nil, response_ms: nil, cert_expires_at: nil)

      transaction do
        outcome = record!(result, at)
        update_columns(next_check_at: at + interval) unless outcome == :ignored
        outcome
      end
    end

    # Overdue, and Flatline has been running all along: a job left over from
    # before a restart waits for the scheduler, which gives heartbeats time.
    def ping_overdue?(at)
      reload
      last_tick = Setting.instance.last_tick_at

      !paused? && next_check_at.present? && next_check_at <= at &&
        last_tick.present? && last_tick >= at - RESTARTED_AFTER
    end

    def alert_on_change(previous_status, result, at)
      if down? && previous_status != "down"
        update_columns(alerted_at: at)
        Alert.notify(self, "down", at:)
      elsif previous_status == "down" && !down?
        Alert.notify(self, "up", at:)
      end

      if website? && !result.down? && cert_expires_at && cert_expires_at < at + CERTIFICATE_WARNING &&
          cert_alerted_for != cert_expires_at
        update_columns(cert_alerted_for: cert_expires_at)
        Alert.notify(self, "certificate", at:)
      end
    end

    def record_failure(result, at, was_down)
      self.consecutive_failures += 1
      self.failing_since ||= at
      self.next_check_at = at + RECHECK_AFTER if website?

      if !was_down && (heartbeat? || consecutive_failures >= failure_threshold)
        change_status("down", failing_since)
        down_periods.create!(started_at: failing_since, reason: result.message)
        DailySummary.add_time(self, failing_since, at, :down_seconds)
      end
    end

    def close_down_period!(at)
      down_periods.ongoing.update_all(ended_at: at)
    end

    def reset_failure_streak
      self.consecutive_failures = 0
      self.failing_since = nil
    end

    def change_status(new_status, at)
      return if status == new_status

      self.status = new_status
      self.status_changed_at = at
    end

    def expected_gap
      return ping_window + GAP_SLACK if heartbeat?

      [ interval, RECHECK_AFTER ].max + GAP_SLACK
    end

    def ensure_ping_token
      self.ping_token = self.class.generate_ping_token if ping_token.blank?
      self.grace_minutes ||= interval_minutes
      self.url = "" # the column is NOT NULL; see the migration that added heartbeats
    end

    def url_must_be_a_website
      uri = URI.parse(url.to_s)
      unless uri.is_a?(URI::HTTP) && (uri.host.to_s.include?(".") || uri.host == "localhost")
        errors.add(:url, "must be a website address, like https://example.com")
      end
    rescue URI::Error
      errors.add(:url, "must be a website address, like https://example.com")
    end
end

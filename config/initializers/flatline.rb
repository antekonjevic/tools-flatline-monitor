# Settings that come from the environment. Everything is configured through
# environment variables (see README), so the public repo holds no secrets.
module Flatline
  VERSION = "1.0.0"

  # Linked from the User-Agent header that every check sends, so website
  # owners can see what is visiting them.
  REPOSITORY_URL = ENV.fetch("FLATLINE_REPOSITORY_URL", "https://github.com/antekonjevic/tools-flatline-monitor")

  USER_AGENT = "Flatline/#{VERSION} (uptime monitor; +#{REPOSITORY_URL})"

  # Password "flatline", used only in development when no digest is set.
  DEVELOPMENT_PASSWORD = "flatline"

  def self.password_digest
    ENV["FLATLINE_PASSWORD_DIGEST"].presence ||
      (Rails.env.local? ? development_password_digest : nil)
  end

  def self.development_password_digest
    @development_password_digest ||= BCrypt::Password.create(DEVELOPMENT_PASSWORD, cost: BCrypt::Engine::MIN_COST)
  end

  # Where links in alerts point.
  def self.base_url
    host = ENV["FLATLINE_HOST"].presence
    host ? "https://#{host}" : "http://localhost:#{ENV.fetch("PORT", 3000)}"
  end

  # Alert settings. Read on every use, so tests can change them; restart
  # both services after editing flatline.env.
  module Alerts
    def self.smtp
      host = ENV["FLATLINE_SMTP_HOST"].presence
      return unless host && from && to.any?

      port = ENV["FLATLINE_SMTP_PORT"].presence&.to_i || 587
      username = ENV["FLATLINE_SMTP_USERNAME"].presence
      {
        address: host, port:,
        user_name: username, password: ENV["FLATLINE_SMTP_PASSWORD"].presence,
        authentication: (:plain if username),
        # Port 465 is TLS from the start; any other port must offer STARTTLS.
        # enable_starttls_auto is set too: Action Mailer's default turns it on,
        # and the mail gem refuses it together with tls.
        tls: port == 465, enable_starttls: port != 465, enable_starttls_auto: false,
        open_timeout: 15, read_timeout: 15
      }
    end

    def self.from = ENV["FLATLINE_ALERT_FROM"].presence
    def self.to = ENV["FLATLINE_ALERT_TO"].to_s.split(",").map(&:strip).compact_blank

    def self.ntfy_url = ENV["FLATLINE_NTFY_URL"].presence
    def self.ntfy_token = ENV["FLATLINE_NTFY_TOKEN"].presence

    # Hours between reminders while a check stays down; nil means off.
    def self.reminder_interval
      hours = ENV["FLATLINE_ALERT_REMINDER_HOURS"].to_f
      hours.positive? ? hours.hours : nil
    end

    # "HH:MM" in Flatline's time zone, or nil when the summary is off.
    def self.daily_summary_at
      match = ENV["FLATLINE_DAILY_SUMMARY_AT"].to_s.strip.match(/\A([01]?\d|2[0-3]):([0-5]\d)\z/)
      match && [ match[1].to_i, match[2].to_i ]
    end
  end
end

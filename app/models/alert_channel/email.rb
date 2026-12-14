# Alerts by email over SMTP (FLATLINE_SMTP_* and FLATLINE_ALERT_FROM/_TO).
module AlertChannel::Email
  def self.configured?
    Flatline::Alerts.smtp.present?
  end

  # Raises when the server refuses or can't be reached, so the job retries.
  def self.deliver(alert)
    AlertMailer.alert(alert).deliver_now
  end

  # For the admin area: where alerts go, without secrets.
  def self.description
    "to #{Flatline::Alerts.to.join(", ")} through #{Flatline::Alerts.smtp[:address]}"
  end
end

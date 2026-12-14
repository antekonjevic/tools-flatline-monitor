# The words of each alert: a short title and a few plain lines, the same for
# email and ntfy.
module AlertText
  extend self

  def for_check(check, kind, at)
    name = label(check)

    case kind
    when "down"
      period = check.current_down_period
      { title: "Down: #{name}",
        body: lines("#{name} is down since #{time(period&.started_at || at)}.", reason(period&.reason || check.last_message)) }
    when "reminder"
      period = check.current_down_period
      since = period&.started_at || check.status_changed_at
      { title: "Still down: #{name}",
        body: lines("#{name} has been down since #{time(since)} (#{duration(at - since)}).",
          reason(period&.reason || check.last_message)) }
    when "up"
      period = check.down_periods.order(:started_at).last
      { title: "Up: #{name}",
        body: lines("#{name} is up again since #{time(at)}.",
          ("It was down from #{time(period.started_at)}, for #{duration(period.duration(at))}." if period),
          ("Reason it was down: #{period.reason}" if period&.reason.present?)) }
    when "certificate"
      days = ((check.cert_expires_at - at) / 1.day).floor
      { title: "Certificate expires soon: #{name}",
        body: lines("The certificate of #{check.host_and_path} expires on #{date(check.cert_expires_at)}" \
          "#{days >= 1 ? ", in #{days} #{"day".pluralize(days)}" : ", within a day"}.",
          "Warning since #{time(at)}.") }
    end
  end

  def test(at)
    { title: "Flatline test alert",
      body: lines("This is a test alert from Flatline, sent #{time(at)}.", "If you can read this, alerts reach you here.") }
  end

  def daily_summary(now)
    checks = Check.in_overview_order(Check.all.to_a)
    troubled = checks.select { |check| check.down? || check.warning? }
    setting = Setting.instance
    failures = Alert.recent_failures(now - 1.day).group(:channel).count

    counts = troubled.map(&:status).tally
    title = if troubled.empty? then "Flatline daily summary: all is well"
    else
      parts = []
      parts << "#{counts["down"]} down" if counts["down"]
      parts << "#{counts["warning"]} #{"warning".pluralize(counts["warning"])}" if counts["warning"]
      "Flatline daily summary: #{parts.join(", ")}"
    end

    body = troubled.map do |check|
      reason = check.down? ? (check.current_down_period&.reason || check.last_message) : check.last_message
      "#{check.down? ? "Down" : "Warning"}: #{label(check)} since #{time(check.status_changed_at)}#{": #{reason}" if reason.present?}"
    end
    if troubled.empty?
      watched = checks.count { |check| !check.paused? }
      body << (watched.zero? ? "Nothing is being watched." : "All #{watched} watched #{"check".pluralize(watched)} are up.")
    end
    paused = checks.count(&:paused?)
    body << "#{paused} paused." if paused.positive?
    body << "Flatline is offline since #{time(setting.offline_since)}." if setting.offline?
    failures.each { |channel, count| body << "#{count} #{"alert".pluralize(count)} could not be sent by #{channel} in the last day." }

    { title:, body: lines(*body) }
  end

  private
    def label(check)
      check.group_name ? "#{check.name} (#{check.group_name})" : check.name
    end

    def reason(text)
      "Reason: #{text}" if text.present?
    end

    def lines(*lines)
      lines.compact.join("\n")
    end

    def time(value)
      I18n.l(value.in_time_zone, format: :alert)
    end

    def date(value)
      I18n.l(value.in_time_zone.to_date, format: :long)
    end

    def duration(seconds)
      ApplicationController.helpers.short_duration(seconds)
    end
end

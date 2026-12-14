# Runs every minute (config/recurring.yml): queues every website that's due
# and every heartbeat whose ping is overdue, and sends reminders and the daily
# summary when they're due.
class ScheduleChecksJob < ApplicationJob
  # If the scheduler hasn't run for this long, the overview and board say
  # checking has stopped instead of showing old results as current.
  STALLED_AFTER = 3.minutes

  def perform(now = Time.current)
    previous_tick = Setting.instance.last_tick_at
    Setting.tick!(now)

    # Flatline was stopped or stuck: missing pings may be its own fault.
    Check.give_heartbeats_time!(now) if previous_tick.nil? || now - previous_tick > Check::RESTARTED_AFTER

    Check.due(now).find_each do |check|
      # Set the next run now, so a lost job (a restart mid-check) doesn't stop
      # the website from being checked again. A heartbeat sets its own when
      # the missing ping is recorded.
      check.update_column(:next_check_at, now + check.interval) if check.website?
      RunCheckJob.perform_later(check)
    end

    Alert.send_reminders(now)
    Alert.send_daily_summary(now)
  end
end

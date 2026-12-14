require "test_helper"

class HeartbeatTest < ActiveSupport::TestCase
  setup do
    travel_to Time.zone.local(2026, 12, 13, 12, 0, 0)
    stub_connectivity(online: true)
  end

  # What the every-minute scheduler does: queue what's due and run it.
  def tick
    perform_enqueued_jobs(only: RunCheckJob) { ScheduleChecksJob.perform_now }
  end

  # Ticks every minute for the given time.
  def run_for(duration)
    (duration / 1.minute).to_i.times do
      travel 1.minute
      tick
    end
  end

  test "gets a secret URL-safe token of at least 128 bits, stored with its digest" do
    heartbeat = create_heartbeat

    assert_match Check::PING_TOKEN_FORMAT, heartbeat.ping_token
    assert_operator heartbeat.ping_token.length, :>=, 22
    assert_equal heartbeat, Check.find_by_ping_token(heartbeat.ping_token)
    assert_nil Check.find_by_ping_token(heartbeat.ping_token.chop)
    assert_nil Check.find_by_ping_token("")
  end

  test "grace defaults to the period" do
    assert_equal 15, create_heartbeat(interval_minutes: 15).grace_minutes
  end

  test "stays pending until its first ping, however long that takes" do
    heartbeat = create_heartbeat
    tick
    run_for 3.hours

    assert heartbeat.reload.pending?
    assert_empty heartbeat.results
  end

  test "goes down after period + grace without a ping, and up again on the next ping" do
    heartbeat = create_heartbeat(interval_minutes: 5, grace_minutes: 5)
    tick
    heartbeat.ping!
    assert heartbeat.reload.up?

    run_for 9.minutes
    assert heartbeat.reload.up?

    run_for 1.minute
    heartbeat.reload
    assert heartbeat.down?
    assert_equal "No ping for 10 minutes", heartbeat.current_down_period.reason

    travel 30.seconds
    heartbeat.ping!
    assert heartbeat.reload.up?
    assert_not heartbeat.current_down_period
  end

  test "keeps counting downtime while the silence lasts" do
    heartbeat = create_heartbeat(interval_minutes: 5, grace_minutes: 5)
    tick
    heartbeat.ping!

    run_for 30.minutes

    heartbeat.reload
    assert_equal 1, heartbeat.down_periods.count
    assert_equal [ "No ping for 10 minutes", "No ping for 15 minutes", "No ping for 20 minutes",
      "No ping for 25 minutes", "No ping for 30 minutes" ], heartbeat.results.where(outcome: "down").order(:checked_at).pluck(:message)
    summary = heartbeat.daily_summaries.sole
    assert_equal 30.minutes.to_i, summary.monitored_seconds
    assert_equal 20.minutes.to_i, summary.down_seconds
  end

  test "a failure ping makes it down at once, with the body as the reason" do
    heartbeat = create_heartbeat
    heartbeat.ping!

    travel 5.minutes
    heartbeat.ping!("disk 91 % full")

    heartbeat.reload
    assert heartbeat.down?
    assert_equal "disk 91 % full", heartbeat.current_down_period.reason
    assert_equal "disk 91 % full", heartbeat.last_message
  end

  test "a restart in the middle of a period doesn't count against it" do
    heartbeat = create_heartbeat(interval_minutes: 5, grace_minutes: 5)
    tick
    heartbeat.ping!                     # 12:00
    run_for 3.minutes                   # Flatline runs until 12:03

    travel 9.minutes                    # stopped until 12:12; the 12:05 and 12:10 pings were lost
    tick
    assert heartbeat.reload.up?

    run_for 9.minutes                   # up to 12:21: the server's 12:15 and 12:20 pings arrive
    assert heartbeat.reload.up?, "gets a full period + grace after the restart"
    heartbeat.ping!
    assert heartbeat.reload.up?
  end

  test "a job left over from before a restart waits for the scheduler" do
    heartbeat = create_heartbeat(interval_minutes: 5, grace_minutes: 5)
    tick
    heartbeat.ping!
    travel 30.minutes

    RunCheckJob.perform_now(heartbeat)

    assert heartbeat.reload.up?
  end

  test "while Flatline is offline a missing ping doesn't count, and afterwards it gets a fresh window" do
    heartbeat = create_heartbeat(interval_minutes: 5, grace_minutes: 5)
    tick
    heartbeat.ping!
    stub_connectivity(online: false)

    run_for 15.minutes
    assert heartbeat.reload.up?
    assert Setting.instance.offline?

    stub_connectivity(online: true)
    run_for 1.minute                    # 12:16: back online, so the window runs to 12:26
    assert_not Setting.instance.offline?
    run_for 9.minutes
    assert heartbeat.reload.up?

    run_for 1.minute
    assert heartbeat.reload.down?
  end

  test "paused heartbeats ignore pings and silence" do
    heartbeat = create_heartbeat
    heartbeat.ping!
    heartbeat.pause!

    assert_equal :ignored, heartbeat.ping!("broken")
    run_for 30.minutes

    assert heartbeat.reload.paused?
    assert_equal 1, heartbeat.results.count
  end

  test "resuming gives a heartbeat that has pinged before a full window" do
    heartbeat = create_heartbeat(interval_minutes: 5, grace_minutes: 5)
    tick
    heartbeat.ping!
    heartbeat.pause!
    run_for 1.hour

    heartbeat.resume!
    run_for 9.minutes
    assert heartbeat.reload.pending?

    run_for 1.minute
    assert heartbeat.reload.down?
  end

  test "replacing the token makes the old one unknown" do
    heartbeat = create_heartbeat
    old = heartbeat.ping_token

    heartbeat.regenerate_ping_token!

    assert_nil Check.find_by_ping_token(old)
    assert_equal heartbeat, Check.find_by_ping_token(heartbeat.ping_token)
  end

  test "has no URL, required text or expected status" do
    heartbeat = Check.new(kind: "heartbeat", name: "x", url: "https://example.com", expected_status: 200)

    assert_not heartbeat.valid?
    assert_equal "", heartbeat.url
    assert heartbeat.errors.of_kind?(:expected_status, :present)
  end
end

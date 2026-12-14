require "test_helper"

class AlertTest < ActiveSupport::TestCase
  setup do
    travel_to Time.zone.local(2026, 12, 13, 12, 0, 0)
    ActionMailer::Base.deliveries.clear
  end

  def emails = ActionMailer::Base.deliveries

  # A website that goes down on its first failed check.
  def down_and_up(check)
    check.record!(probe_result("up"))
    travel 5.minutes
    check.record!(probe_result("down", message: "HTTP 502, expected 426", http_status: 502))
    travel 1.minute
    check.record!(probe_result("down", message: "HTTP 502, expected 426", http_status: 502))
    travel 1.minute
    check.record!(probe_result("up"))
  end

  test "going down and coming back up send one email and one ntfy message each" do
    with_alert_channels do
      ntfy = stub_ntfy
      check = create_check(name: "Relay", group_name: "Chat", url: "https://relay.example.com/v1", failure_threshold: 1)

      perform_enqueued_jobs { down_and_up(check) }

      assert_equal [ "Down: Relay (Chat)", "Up: Relay (Chat)" ], emails.map(&:subject)
      assert_requested ntfy, times: 2
      assert_equal [ "owner@example.com" ], emails.first.to

      down = emails.first.body.to_s
      assert_match "Relay (Chat) is down since Dec 13 2026, 12:05 UTC", down
      assert_match "Reason: HTTP 502, expected 426", down
      assert_match "http://localhost:3000/websites/#{check.id}", down
      assert_match "It was down from Dec 13 2026, 12:05 UTC, for 2 min.", emails.last.body.to_s

      assert_requested(:post, "https://ntfy.example.com/") do |request|
        payload = JSON.parse(request.body)
        payload["topic"] == "flatline-test" && payload["title"] == "Down: Relay (Chat)" && payload["priority"] == 4 &&
          payload["click"] == "http://localhost:3000/websites/#{check.id}"
      end
      assert_equal 4, Alert.where(status: "sent").count
    end
  end

  test "a check that stays down is alerted once" do
    with_alert_channels do
      stub_ntfy
      check = create_check(failure_threshold: 1)

      perform_enqueued_jobs do
        check.record!(probe_result("down"))
        5.times do
          travel 1.minute
          check.record!(probe_result("down"))
        end
      end

      assert_equal 1, emails.size
      assert_equal 2, Alert.count
    end
  end

  test "reminders, when on, repeat while a check stays down" do
    with_alert_channels do
      with_env("FLATLINE_ALERT_REMINDER_HOURS" => "2") do
        stub_ntfy
        check = create_check(failure_threshold: 1)
        perform_enqueued_jobs do
          check.record!(probe_result("down", message: "Connection refused"))

          travel 1.hour
          Alert.send_reminders
          travel 61.minutes
          Alert.send_reminders
          Alert.send_reminders
        end

        assert_equal [ "Down: Example", "Still down: Example" ], emails.map(&:subject)
        assert_match "has been down since Dec 13 2026, 12:00 UTC (2 h 1 min)", emails.last.body.to_s
      end
    end
  end

  test "a heartbeat's failure ping is alerted with its body as the reason" do
    with_alert_channels do
      stub_ntfy
      heartbeat = create_heartbeat(name: "Report server")

      perform_enqueued_jobs { heartbeat.ping!("report: store at 84 % of 8 GB") }

      assert_equal "Down: Report server", emails.sole.subject
      assert_match "Reason: report: store at 84 % of 8 GB", emails.sole.body.to_s
      assert_match "/websites/#{heartbeat.id}", emails.sole.body.to_s
    end
  end

  test "pending and paused checks send nothing, and the first good result isn't an up alert" do
    with_alert_channels do
      check = create_check
      perform_enqueued_jobs { check.record!(probe_result("up")) }
      check.pause!
      perform_enqueued_jobs { check.record!(probe_result("down")) }

      assert_equal 0, Alert.count
    end
  end

  test "a failing channel is retried, then reported, without holding up the other" do
    with_alert_channels do
      ntfy = stub_ntfy(status: 503)
      check = create_check(failure_threshold: 1)

      perform_enqueued_jobs { check.record!(probe_result("down")) }

      assert_equal 1, emails.size
      assert_requested ntfy, times: DeliverAlertJob::ATTEMPTS
      failed = Alert.find_by(channel: "ntfy")
      assert failed.failed?
      assert_equal DeliverAlertJob::ATTEMPTS, failed.attempts
      assert_equal "Failed: HTTP 503", failed.error
      assert_equal({ "ntfy" => 1 }, Alert.recent_failures.group(:channel).count)
    end
  end

  test "a channel that recovers while retrying is sent" do
    with_alert_channels do
      stub_request(:post, "https://ntfy.example.com/").to_return({ status: 500 }, { status: 200 })

      perform_enqueued_jobs { Alert.send_test }

      assert Alert.find_by(channel: "ntfy").sent?
      assert_equal 2, Alert.find_by(channel: "ntfy").attempts
    end
  end

  test "sends only to the channels that are set up" do
    with_env("FLATLINE_NTFY_URL" => "https://ntfy.example.com/topic", "FLATLINE_SMTP_HOST" => nil) do
      assert_equal [ "ntfy" ], Alert.configured_channels
    end
    with_env("FLATLINE_SMTP_HOST" => "smtp.example.com", "FLATLINE_ALERT_FROM" => "a@example.com", "FLATLINE_ALERT_TO" => nil) do
      assert_empty Alert.configured_channels, "email needs a recipient"
    end
  end

  test "a certificate close to expiry is alerted once" do
    with_alert_channels do
      stub_ntfy
      check = create_check
      expiring = Probe::Result.new(outcome: "warning", message: "Certificate expires in 10 days", http_status: 200,
        response_ms: 100, cert_expires_at: 10.days.from_now)

      perform_enqueued_jobs do
        3.times do
          check.record!(expiring)
          travel 5.minutes
        end
      end

      assert_equal "Certificate expires soon: Example", emails.sole.subject
      assert_match "expires on December 23, 2026, in 10 days", emails.sole.body.to_s
    end
  end

  test "the daily summary goes out once a day, at the set time or the first run after it" do
    with_alert_channels do
      with_env("FLATLINE_DAILY_SUMMARY_AT" => "13:30") do
        stub_ntfy
        create_check(name: "Fine").record!(probe_result("up"))
        broken = create_check(name: "Broken", failure_threshold: 1)

        perform_enqueued_jobs do
          broken.record!(probe_result("down", message: "Connection refused"))
          ActionMailer::Base.deliveries.clear

          Alert.send_daily_summary
          travel 2.hours
          Alert.send_daily_summary
          travel 5.minutes
          Alert.send_daily_summary
        end

        assert_equal "Flatline daily summary: 1 down", emails.sole.subject
        assert_match "Down: Broken since Dec 13 2026, 12:00 UTC: Connection refused", emails.sole.body.to_s

        perform_enqueued_jobs do
          broken.record!(probe_result("up"))
          ActionMailer::Base.deliveries.clear
          travel 1.day
          Alert.send_daily_summary
        end
        assert_equal "Flatline daily summary: all is well", emails.sole.subject
        assert_match "All 2 watched checks are up.", emails.sole.body.to_s
      end
    end
  end

  # Tests deliver to Action Mailer's test method, so this builds what real
  # delivery uses: Action Mailer's SMTP defaults with Flatline's settings on top.
  # Setting up the session doesn't connect.
  test "an SMTP session can be set up, with TLS on port 465 and STARTTLS on 587" do
    alert = Alert.new(kind: "test", channel: "email", title: "Flatline test alert", body: "Test")
    previous = AlertMailer.delivery_method
    AlertMailer.delivery_method = :smtp

    { "465" => true, "587" => false }.each do |port, tls|
      with_env(ALERT_ENV.merge("FLATLINE_SMTP_PORT" => port)) do
        smtp = AlertMailer.alert(alert).message.delivery_method.send(:build_smtp_session)

        assert_equal tls, smtp.tls?, "TLS on port #{port}"
        assert_equal !tls, smtp.starttls_always?, "STARTTLS on port #{port}"
      end
    end
  ensure
    AlertMailer.delivery_method = previous
  end

  test "ntfy topics can live under a path, and a token is sent as a bearer token" do
    with_env("FLATLINE_NTFY_URL" => "https://example.com/ntfy/alerts", "FLATLINE_NTFY_TOKEN" => "tk_secret") do
      stub = stub_request(:post, "https://example.com/ntfy/")
        .with(headers: { "Authorization" => "Bearer tk_secret" }, body: hash_including("topic" => "alerts"))

      perform_enqueued_jobs { Alert.send_test }

      assert_requested stub
      assert_equal "through example.com", AlertChannel::Ntfy.description
    end
  end
end

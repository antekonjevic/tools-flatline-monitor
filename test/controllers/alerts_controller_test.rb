require "test_helper"

class AlertsControllerTest < ActionDispatch::IntegrationTest
  setup { sign_in }

  test "shows the channels and recent alerts, with failures" do
    with_alert_channels do
      Alert.create!(kind: "test", channel: "ntfy", title: "Flatline test alert", body: "x", status: "failed", error: "Failed: HTTP 503")

      get alerts_path

      assert_response :success
      assert_select "dd", /On, to owner@example.com through smtp.example.com/
      assert_select "dd", /On, through ntfy.example.com/
      assert_select "td", /Failed: HTTP 503/
      assert_select ".banner", /1 alert by ntfy/
      assert_no_match "flatline-test", response.body, "the ntfy topic isn't shown"
    end
  end

  test "the test button reaches every channel" do
    with_alert_channels do
      ntfy = stub_ntfy

      perform_enqueued_jobs { post alerts_path }

      assert_redirected_to alerts_path
      assert_equal "Flatline test alert", ActionMailer::Base.deliveries.sole.subject
      assert_requested ntfy
    end
  end

  test "the test button says when no channel is set up" do
    with_env("FLATLINE_SMTP_HOST" => nil, "FLATLINE_NTFY_URL" => nil) do
      post alerts_path

      assert_redirected_to alerts_path
      assert_match "No alert channel", flash[:alert]
    end
  end
end

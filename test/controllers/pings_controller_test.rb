require "test_helper"

class PingsControllerTest < ActionDispatch::IntegrationTest
  setup do
    @heartbeat = create_heartbeat
    @token = @heartbeat.ping_token
  end

  test "a GET or POST says all is well" do
    get "/ping/#{@token}"
    assert_response :success
    assert_equal "ok", response.body
    assert @heartbeat.reload.up?

    travel 2.seconds
    post "/ping/#{@token}"
    assert_response :success
    assert_equal 2, @heartbeat.results.count
  end

  test "a failure ping takes the plain-text body as the reason, also when sent as form data" do
    post "/ping/#{@token}/fail", params: "disk 91 % full", headers: { "Content-Type" => "application/x-www-form-urlencoded" }

    assert_response :success
    assert_equal "ok", response.body
    assert @heartbeat.reload.down?
    assert_equal "disk 91 % full", @heartbeat.current_down_period.reason
  end

  test "the reason is cut to 500 characters, without control characters" do
    post "/ping/#{@token}/fail", params: "report:\tstore at\n84 %\e[31m #{"x" * 600}", headers: { "Content-Type" => "text/plain" }

    message = @heartbeat.reload.last_message
    assert_equal 500, message.length
    assert message.start_with?("report: store at 84 % [31m xxx")
  end

  test "an empty failure ping still counts" do
    post "/ping/#{@token}/fail"

    assert @heartbeat.reload.down?
    assert_equal "Failure reported, without a reason", @heartbeat.last_message
  end

  test "a body over 10 KB is refused" do
    post "/ping/#{@token}/fail", params: "x" * (10.kilobytes + 1), headers: { "Content-Type" => "text/plain" }

    assert_response :content_too_large
    assert @heartbeat.reload.pending?
  end

  test "an unknown or replaced token gets a bare 404" do
    get "/ping/#{@token.chop}#{@token.end_with?("x") ? "y" : "x"}"
    assert_response :not_found
    assert_empty response.body

    @heartbeat.regenerate_ping_token!
    post "/ping/#{@token}/fail", params: "broken"
    assert_response :not_found
    assert @heartbeat.reload.pending?
  end

  test "other methods and paths under /ping are a bare 404" do
    get "/ping/#{@token}/fail"
    assert_response :not_found
    put "/ping/#{@token}"
    assert_response :not_found
    get "/ping"
    assert_response :not_found
    assert @heartbeat.reload.pending?
  end

  test "websites have no ping URL" do
    website = create_check
    website.update_columns(ping_token: "a" * 32, ping_token_digest: Check.digest_ping_token("a" * 32))

    get "/ping/#{"a" * 32}"

    assert_response :not_found
  end

  test "a burst of pings gets 429" do
    get "/ping/#{@token}"
    get "/ping/#{@token}"
    post "/ping/#{@token}/fail", params: "broken"

    assert_response :too_many_requests
    assert_equal 1, @heartbeat.results.count

    travel 2.seconds # travel drops fractions of a second
    get "/ping/#{@token}"
    assert_response :success
  end

  test "needs no session or CSRF token" do
    ActionController::Base.allow_forgery_protection = true
    post "/ping/#{@token}"
    assert_response :success
  ensure
    ActionController::Base.allow_forgery_protection = false
  end

  test "the token never reaches the request log" do
    log = StringIO.new
    logger = ActiveSupport::Logger.new(log)
    previous = Rails.logger
    Rails.logger = logger
    ActionController::Base.logger = ActionController::API.logger = logger

    post "/ping/#{@token}/fail", params: "broken"
    get "/ping/#{@token}/fail"
    delete "/ping/#{@token}"

    assert_match "/ping/[FILTERED]", log.string
    assert_no_match @token, log.string
  ensure
    Rails.logger = ActionController::Base.logger = ActionController::API.logger = previous
  end

  test "the logged path hides the token" do
    request = ActionDispatch::Request.new(Rack::MockRequest.env_for("/ping/#{@token}/fail"))

    assert_equal "/ping/[FILTERED]/fail", request.filtered_path
    assert_equal "/websites/1", ActionDispatch::Request.new(Rack::MockRequest.env_for("/websites/1")).filtered_path
  end
end

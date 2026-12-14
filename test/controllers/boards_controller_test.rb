require "test_helper"

class BoardsControllerTest < ActionDispatch::IntegrationTest
  test "shows every website without a password" do
    create_check(name: "Shop", url: "https://shop.example.com/")

    get board_path(token: Setting.instance.board_token)

    assert_response :success
    assert_select ".check-name", "Shop"
    assert_select "a.check-url[href='https://shop.example.com/'][rel~=noreferrer]"
    assert_select ".bars"
    assert_select ".last-check"
    assert_select "form", count: 0
  end

  test "shows heartbeats without their ping token" do
    heartbeat = create_heartbeat(name: "Relay server")
    heartbeat.ping!

    get board_path(token: Setting.instance.board_token)

    assert_select ".check-name", "Relay server"
    assert_select "span.check-url", "Heartbeat, every 5 minutes"
    assert_no_match heartbeat.ping_token, response.body
  end

  test "never shows alert failures" do
    Alert.create!(kind: "test", channel: "email", title: "t", body: "b", status: "failed", error: "Net::SMTPAuthenticationError: 535")

    get board_path(token: Setting.instance.board_token)

    assert_no_match "SMTP", response.body
  end

  test "doesn't leak the link and stays out of search engines" do
    get board_path(token: Setting.instance.board_token)

    assert_equal "no-referrer", response.headers["Referrer-Policy"]
    assert_match "noindex", response.headers["X-Robots-Tag"]
    assert_select "meta[name=robots][content*=noindex]"
  end

  test "shows a list by default and a grid when asked" do
    create_check(name: "Shop", url: "https://shop.example.com/")
    token = Setting.instance.board_token

    get board_path(token: token)
    assert_select ".board-list"
    assert_select ".bars rect", count: Check::BAR_DAYS
    assert_select ".board-list.board-grid", count: 0
    assert_select ".view-option[aria-current=page][title=List]"

    get board_path(token: token, view: "grid")
    assert_select ".board-list.board-grid .check-name", "Shop"
    assert_select ".bars rect", count: BoardsController::GRID_BAR_DAYS
    assert_select ".bars[aria-label^=?]", "Last 30 days"
    assert_select ".view-option[aria-current=page][title=Grid]"
    assert_select ".view-option[href=?]", board_path(token: token, view: "list")

    get board_path(token: token, view: "nonsense")
    assert_select ".board-list.board-grid", count: 0
  end

  test "a wrong token is not found" do
    get board_path(token: "x" * 32)

    assert_response :not_found
    assert_select "h1", "This board link doesn't work"
    assert_select ".check-name", count: 0
  end

  test "the old link stops working once replaced" do
    old_token = Setting.instance.board_token
    sign_in
    patch board_link_path

    get board_path(token: old_token)
    assert_response :not_found

    get board_path(token: Setting.instance.board_token)
    assert_response :success
  end

  test "shows when Flatline is offline" do
    Setting.mark_offline!

    get board_path(token: Setting.instance.board_token)

    assert_select ".banner-offline"
  end
end

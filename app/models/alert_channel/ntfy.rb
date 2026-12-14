require "net/http"

# Alerts as push notifications through ntfy (https://ntfy.sh), which needs no
# account. FLATLINE_NTFY_URL is the server and topic, like
# https://ntfy.sh/my-secret-topic; FLATLINE_NTFY_TOKEN is optional.
#
# Published as JSON to the server, so names with accents arrive intact.
module AlertChannel::Ntfy
  TIMEOUT = 15 # seconds
  TAGS = { "down" => "rotating_light", "reminder" => "rotating_light", "up" => "white_check_mark",
           "certificate" => "warning", "summary" => "clipboard", "test" => "bell" }.freeze

  class Failed < StandardError; end

  def self.configured?
    Flatline::Alerts.ntfy_url.present?
  end

  def self.deliver(alert)
    server, topic = split(Flatline::Alerts.ntfy_url)
    payload = { topic:, title: alert.title, message: alert.body, tags: [ TAGS[alert.kind] ].compact,
                priority: alert.urgent? ? 4 : 3, click: alert.url }.compact

    headers = { "Content-Type" => "application/json", "User-Agent" => Flatline::USER_AGENT }
    headers["Authorization"] = "Bearer #{Flatline::Alerts.ntfy_token}" if Flatline::Alerts.ntfy_token

    response = Net::HTTP.start(server.host, server.port, use_ssl: server.scheme == "https",
      open_timeout: TIMEOUT, read_timeout: TIMEOUT, ssl_timeout: TIMEOUT, write_timeout: TIMEOUT) do |http|
      http.post(server.request_uri, payload.to_json, headers)
    end
    raise Failed, "HTTP #{response.code} #{response.message}".strip unless response.is_a?(Net::HTTPSuccess)
  end

  # The topic is a secret of sorts (anyone who knows it can subscribe), so
  # only the server is shown.
  def self.description
    "through #{split(Flatline::Alerts.ntfy_url).first.host}"
  rescue URI::Error, Failed
    "(the address in FLATLINE_NTFY_URL isn't valid)"
  end

  # "https://ntfy.sh/topic" => [URI("https://ntfy.sh/"), "topic"]
  def self.split(url)
    uri = URI(url)
    segments = uri.path.split("/").compact_blank
    raise Failed, "FLATLINE_NTFY_URL needs a topic, like https://ntfy.sh/my-topic" unless uri.is_a?(URI::HTTP) && segments.any?

    topic = segments.pop
    [ URI.join(uri, "/#{segments.map { "#{it}/" }.join}"), topic ]
  end
end

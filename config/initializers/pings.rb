# Heartbeat ping URLs (PingsController) carry a secret token in the path, and
# failure pings carry a plain-text body.

module Flatline
  PING_PATH = %r{\A/ping/[^/?]+}

  # Rails logs the path of every request ("Started POST /ping/..."), and
  # parameter filtering only covers query strings, so the token is replaced
  # before it's logged.
  module FilteredPingPath
    def filtered_path
      path.match?(PING_PATH) ? super.sub(PING_PATH, "/ping/[FILTERED]") : super
    end
  end

  # A ping's body is a plain-text reason, whatever Content-Type the sender
  # used. `curl -d "disk 91 % full"` sends it as form data, which Rails would
  # try to parse (and refuse, for the lone %) before the controller runs.
  class PlainPingBody
    def initialize(app)
      @app = app
    end

    def call(env)
      env["CONTENT_TYPE"] = "text/plain" if env["PATH_INFO"].to_s.match?(PING_PATH)
      @app.call(env)
    end
  end
end

ActiveSupport.on_load(:action_dispatch_request) { prepend Flatline::FilteredPingPath }
# First, before Rack::MethodOverride reads form bodies looking for _method.
Rails.application.config.middleware.insert 0, Flatline::PlainPingBody

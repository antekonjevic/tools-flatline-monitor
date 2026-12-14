require_relative "boot"

require "rails"
# Pick the frameworks you want:
require "active_model/railtie"
require "active_job/railtie"
require "action_mailer/railtie"
require "active_record/railtie"
# require "active_storage/engine"
require "action_controller/railtie"
# require "action_mailbox/engine"
# require "action_text/engine"
require "action_view/railtie"
# require "action_cable/engine"
require "rails/test_unit/railtie"

# Require the gems listed in Gemfile, including any gems
# you've limited to :test, :development, or :production.
Bundler.require(*Rails.groups)

module Flatline
  class Application < Rails::Application
    # Initialize configuration defaults for originally generated Rails version.
    config.load_defaults 8.1

    # Please, add to the `ignore` list any other `lib` subdirectories that do
    # not contain `.rb` files, or that should not be reloaded or eager loaded.
    # Common ones are `templates`, `generators`, or `middleware`, for example.
    config.autoload_lib(ignore: %w[assets tasks])

    # Configuration for the application, engines, and railties goes here.
    #
    # These settings can be overridden in specific environments using the files
    # in config/environments, which are processed later.
    #
    # Times are shown, and days for the daily bars are counted, in this zone.
    config.time_zone = ENV.fetch("FLATLINE_TIME_ZONE", "UTC").presence || "UTC"

    # Let running checks finish before the worker stops during a deploy.
    # A check gives up after 30 seconds, so this leaves room to spare.
    config.solid_queue.shutdown_timeout = 40.seconds

    # Alerts by email; the SMTP server comes from flatline.env with each
    # message (see Flatline::Alerts and AlertMailer).
    config.action_mailer.delivery_method = :smtp
  end
end

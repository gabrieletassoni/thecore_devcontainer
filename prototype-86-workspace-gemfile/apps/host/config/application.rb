require_relative "boot"
require "rails"
Bundler.require(*Rails.groups)

module Host
  class Application < Rails::Application
    config.load_defaults 8.1
    config.eager_load = false
    config.logger = Logger.new(nil)
  end
end

# frozen_string_literal: true

require_relative 'boot'
require 'action_controller/railtie'

Bundler.require(*Rails.groups)

module TwoStageApp
  class Application < Rails::Application
    config.load_defaults 8.1
    config.eager_load = true
    config.logger = Logger.new($stdout)
    config.secret_key_base = 'fixture-only-not-a-secret'
  end
end

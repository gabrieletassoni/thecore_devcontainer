# shellcheck shell=bash
# Sourced by test/workspace.sh and test/workspace-tool.sh, which set REPO.
#
# A minimal Rails app (Active Record, minitest) in $1 with the standard
# database.yml, its Gemfile at $2 (relative to $1/config). Its tests append the
# database they run on to $DB_LOG; PARALLEL=1 runs them on two processes.
rails_app() {
  local app=$1 gemfile=$2
  mkdir -p "$app/bin" "$app/config" "$app/db" "$app/test"
  cp "$REPO/workspace-template/rails/database.yml" "$app/config/database.yml"
  cat > "$app/bin/rails" <<'RUBY'
#!/usr/bin/env ruby
APP_PATH = File.expand_path("../config/application", __dir__)
require_relative "../config/boot"
require "rails/commands"
RUBY
  chmod +x "$app/bin/rails"
  echo "ENV[\"BUNDLE_GEMFILE\"] ||= File.expand_path(\"$gemfile\", __dir__); require \"bundler/setup\"" > "$app/config/boot.rb"
  cat > "$app/config/application.rb" <<'RUBY'
require_relative "boot"
require "rails"
require "active_record/railtie"
require "rails/test_unit/railtie"
Bundler.require(*Rails.groups)
module Fixture
  class Application < Rails::Application
    config.load_defaults 8.1
    config.eager_load = false
  end
end
RUBY
  echo 'require_relative "application"; Rails.application.initialize!' > "$app/config/environment.rb"
  echo 'require_relative "config/application"; Rails.application.load_tasks' > "$app/Rakefile"
  cat > "$app/db/schema.rb" <<'RUBY'
ActiveRecord::Schema[8.1].define(version: 1) do
  create_table :items do |t|
    t.string :name
  end
end
RUBY
  cat > "$app/test/test_helper.rb" <<'RUBY'
ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"
class ActiveSupport::TestCase
  parallelize(workers: 2, threshold: 1) if ENV["PARALLEL"]
end
RUBY
  cat > "$app/test/db_test.rb" <<'RUBY'
require_relative "test_helper"
class DbTest < ActiveSupport::TestCase
  4.times do |i|
    test "writes on its database #{i}" do
      Item.create!(name: "t#{i}")
      File.open(ENV.fetch("DB_LOG"), "a") { |f| f.puts ActiveRecord::Base.connection.current_database }
    end
  end
end
class Item < ActiveRecord::Base; end
RUBY
}

# frozen_string_literal: true

ENV["RAILS_ENV"] = "test"
require File.expand_path("../config/environment", __dir__)
require "rails/test_help"
require "minitest/rails"
require "minitest/rails/capybara"

# Uncomment for awesome colorful output
require "minitest/pride"

module ActiveSupport
  class TestCase
    # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
    fixtures :all
    # Add more helper methods to be used by all tests here...
    include FactoryBot::Syntax::Methods
    include Warden::Test::Helpers
  end
end

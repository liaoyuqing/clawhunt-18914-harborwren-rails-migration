ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    parallelize(workers: 1)
  end
end

module HarborWrenTestSetup
  def setup
    HarborWren::Seeder.reset!
  end
end

class ActiveSupport::TestCase
  include HarborWrenTestSetup
end

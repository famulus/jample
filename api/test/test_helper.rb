ENV['RAILS_ENV'] ||= 'test'
require_relative '../config/test_database'
require_relative '../config/environment'
require 'rails/test_help'

# Never run tests against the development database (it holds the real library).
test_db = ActiveRecord::Base.connection_db_config.database.to_s
abort "Refusing to run tests against database '#{test_db}'" unless File.basename(test_db).start_with?("jample_test")

class ActiveSupport::TestCase
  # Run tests in parallel with specified workers
  parallelize(workers: :number_of_processors)

  # Setup all fixtures in test/fixtures/*.yml for all tests in alphabetical order.
  fixtures :all

  # Add more helper methods to be used by all tests here...
end

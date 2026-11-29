# DATABASE_URL (from .env) overrides database.yml for every environment, so without this the
# test suite would run against the development database, which holds the real music library.
# In the test environment, point it at a separate database on the same server instead.
# Required from config/boot.rb (for `RAILS_ENV=test bin/rails ...`) and test/test_helper.rb
# (for `bin/rails test`, which sets RAILS_ENV only after boot.rb has run, so boot.rb also checks
# whether the command is `test` or `test:...`).
test_env = ENV["RAILS_ENV"] == "test" || ARGV.first.to_s.match?(/\Atest(:|\z)/)
if test_env && ENV["DATABASE_URL"].to_s != "" && !ENV["DATABASE_URL"].include?("/jample_test")
  ENV["DATABASE_URL"] = ENV["DATABASE_URL"].sub(%r{/[^/?]*(\?|\z)}, '/jample_test\\1')
end

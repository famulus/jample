# Each environment's SQLite file is named in config/database.yml. A DATABASE_URL in the
# environment (api/.env used to hold a Postgres one, and env_file passes it to the container)
# would override that for every environment, including test, so drop it before Rails reads the
# database configuration. Required from config/boot.rb and test/test_helper.rb.
ENV.delete("DATABASE_URL")

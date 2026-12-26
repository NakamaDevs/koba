import Config

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :koba, Koba.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  port: 54391,
  database: "koba_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2,
  # The processes of one test share a connection. On a busy computer, one of them can wait for it
  # longer than the 50 ms of the default, and this is not an error.
  queue_target: 5_000,
  queue_interval: 10_000

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :koba, KobaWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "XaFFS6w+WBkfhxVo8aBa+KIvVe/McVrSwI75wwNmGBeEMtDgocRbHSxfE88ebZLR",
  server: false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true

config :koba, start_jido: false

# A test shows no notification on the computer of the owner.
config :koba, notify: false

# A page in a test shows each change at once.
config :koba, :page_pause, 0

# A new agent that says nothing asks something at once.
config :koba, :work_quiet, 0

# Koba looks often at the session of a model: for its answer, and if it is still open.
config :koba, :model_look, {20, 100}

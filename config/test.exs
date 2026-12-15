import Config

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :zcash_explorer, ZcashExplorerWeb.Endpoint,
  http: [port: 4002],
  server: false

# No warmers in tests: each test puts what it needs in the cache, and nothing
# calls a node. Port 1 refuses at once if a test does reach the RPC client.
config :zcash_explorer, :warmers, false

config :zcash_explorer, Zcashex,
  zcashd_hostname: "127.0.0.1",
  zcashd_port: "1",
  zcashd_username: "",
  zcashd_password: "",
  vk_cpus: "0.2",
  vk_mem: "512M",
  vk_runnner_image: "none",
  zcash_network: "mainnet"

# Print only warnings and errors during test
config :logger, level: :warning

# frozen_string_literal: true

module Desk
  # Every setting is read from the ENV variable of the same name, upper-cased
  # (SECRET_KEY_BASE, STORAGE_DIR, ...): the shared Workshop Desk contract names.
  class Settings < Hanami::Settings
    setting :secret_key_base, constructor: Types::String
    setting :storage_dir, default: "storage", constructor: Types::String
    setting :mail_sink_dir, default: "mail", constructor: Types::String
    setting :seed_path, default: "../contract/seed.json", constructor: Types::String
    setting :workshop_fail_mail_once, default: false, constructor: Types::Params::Bool
    setting :workshop_test_routes, default: false, constructor: Types::Params::Bool
  end
end

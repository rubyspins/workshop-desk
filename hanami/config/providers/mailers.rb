# frozen_string_literal: true

# Replaces Hanami's default :mailers provider (SMTP from SMTP_* env vars, otherwise the test
# delivery method). Workshop Desk delivers into a directory of .eml files, the contract's mail
# sink; the test env keeps Hanami's in-memory test delivery.
Hanami.app.register_provider :mailers, namespace: true do
  start do
    require "hanami/mailer"

    delivery =
      if Hanami.env?(:test)
        Hanami::Mailer::Delivery::Test.new
      else
        Desk::Mail::FileSink.new(dir: target["settings"].mail_sink_dir)
      end

    register "delivery_method", delivery
  end
end

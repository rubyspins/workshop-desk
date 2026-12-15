# The demo never sends real mail: confirmations land in MAIL_SINK_DIR as .eml files.
require Rails.root.join("lib/file_sink_delivery").to_s

ActionMailer::Base.add_delivery_method :sink, FileSinkDelivery,
                                       location: ENV.fetch("MAIL_SINK_DIR") { Rails.root.join("tmp/mail").to_s }

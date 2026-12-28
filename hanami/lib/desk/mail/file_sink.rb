# frozen_string_literal: true

require "fileutils"
require "hanami/mailer"
require "mail"

module Desk
  module Mail
    # A Hanami Mailer delivery method that writes each message as an RFC 822 file. The file is
    # named after the X-Booking-Id header and renamed into place, so a retried delivery replaces
    # the same file: at-least-once delivery into an idempotent sink.
    class FileSink
      def initialize(dir:) = @dir = dir

      def call(message)
        FileUtils.mkdir_p(@dir)
        id = message.headers.fetch("X-Booking-Id")
        path = File.join(@dir, "booking-#{id}.eml")
        File.write("#{path}.tmp", to_mail(message).to_s)
        File.rename("#{path}.tmp", path)
        Hanami::Mailer::Delivery::Result.new(message:, response: path)
      rescue StandardError => e
        Hanami::Mailer::Delivery::Result.new(message:, success: false, error: e)
      end

      private

      def to_mail(message)
        mail = ::Mail.new
        mail.from = message.from
        mail.to = message.to
        mail.subject = message.subject
        mail.charset = message.charset
        message.headers.each { |key, value| mail[key] = value }
        text = message.text_body
        html = message.html_body
        mail.text_part = ::Mail::Part.new do
          content_type "text/plain; charset=UTF-8"
          body text
        end
        mail.html_part = ::Mail::Part.new do
          content_type "text/html; charset=UTF-8"
          body html
        end
        mail
      end
    end
  end
end

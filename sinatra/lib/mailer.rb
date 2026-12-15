# Confirmation delivery for bin/worker: pending rows from the outbox, rendered with ERB
# templates into one .eml file per confirmation (renamed into place, so a retry replaces
# the same file: at-least-once delivery into an idempotent sink).
require "erb"
require_relative "models"

module Mailer
  TEMPLATES = File.expand_path("../views/mail", __dir__)

  def self.deliver_pending(limit = 20)
    rows = Confirmation.where(status: "pending").order(:id).limit(limit).eager(booking: [:user, :workshop]).all
    rows.each { |c| deliver(c) }
    rows.size
  end

  def self.deliver(confirmation)
    attempts = confirmation.attempts + 1
    raise IOError, "simulated transient mail failure" if ENV["WORKSHOP_FAIL_MAIL_ONCE"] == "1" && confirmation.attempts.zero?
    write(confirmation)
    confirmation.update(status: "sent", attempts: attempts, sent_at: Time.now.utc, last_error: nil)
    puts "worker: sent confirmation #{confirmation.id}"
  rescue StandardError => e
    status = attempts >= Confirmation::MAX_ATTEMPTS ? "failed" : "pending"
    confirmation.update(status: status, attempts: attempts, last_error: e.message)
    puts "worker: confirmation #{confirmation.id} attempt #{attempts} failed (#{e.message}); #{status}"
  end

  def self.write(confirmation)
    FileUtils.mkdir_p(Desk.mail_dir)
    path = File.join(Desk.mail_dir, "confirmation-#{confirmation.id}.eml")
    File.write("#{path}.tmp", render(confirmation))
    File.rename("#{path}.tmp", path)
  end

  def self.render(confirmation)
    booking = confirmation.booking
    user = booking.user
    workshop = booking.workshop
    boundary = "desk-#{confirmation.id}"
    text = ERB.new(File.read(File.join(TEMPLATES, "booked.text.erb"), encoding: "UTF-8")).result(binding)
    html = ERB.new(File.read(File.join(TEMPLATES, "booked.html.erb"), encoding: "UTF-8")).result(binding)
    [
      "From: Workshop Desk <desk@example.test>", "To: #{user.name} <#{user.email}>",
      "Subject: Booking confirmed: #{workshop.title}", "X-Booking-Id: #{booking.id}", "MIME-Version: 1.0",
      %(Content-Type: multipart/alternative; boundary="#{boundary}"), "",
      "--#{boundary}", "Content-Type: text/plain; charset=UTF-8", "Content-Transfer-Encoding: 8bit", "", text,
      "--#{boundary}", "Content-Type: text/html; charset=UTF-8", "Content-Transfer-Encoding: 8bit", "", html,
      "--#{boundary}--", ""
    ].join("\r\n")
  end

  def self.h(text) = ERB::Util.html_escape(text.to_s)
end

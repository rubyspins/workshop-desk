require_relative "helper"

class MailTest < AcceptanceTest
  def test_each_committed_booking_gets_exactly_one_confirmation
    skip "mail sink #{MAIL_DIR} not readable" unless Dir.exist?(MAIL_DIR)
    title = unique("Mail")
    id = create_workshop(capacity: 3, title: title)
    booking = book_api(mei, id).json["id"]
    files = wait_until(30) { (f = mails_for(booking)).empty? ? nil : f }
    refute_nil files, "no confirmation for booking #{booking} in #{MAIL_DIR} after 30 s"
    sleep 2 # a duplicate would show up here
    files = mails_for(booking)
    assert_equal 1, files.size, "exactly one visible confirmation"
    mail = File.read(files.first, encoding: "UTF-8")
    assert_match(/^To: .*#{Regexp.escape(MEI)}/i, mail)
    assert_match(/^Subject: .*Booking confirmed/i, mail)
    assert_includes mail, title
    assert_match %r{multipart/alternative}i, mail
    assert_match %r{text/html}i, mail
  end

  def test_rolled_back_booking_sends_nothing
    skip "mail sink #{MAIL_DIR} not readable" unless Dir.exist?(MAIL_DIR)
    before = Dir[File.join(MAIL_DIR, "*.eml")].size
    r = book_api(mei, 2) # sold out: the transaction refuses, nothing commits
    assert_equal 409, r.status
    sleep 3
    after = Dir[File.join(MAIL_DIR, "*.eml")].map { |f| File.read(f, encoding: "UTF-8") }
    # Other tests may book concurrently in the same run, so look for this booking only.
    assert(after.none? { |m| m =~ /Tsume Shogi Clinic/ && m =~ /^To: .*#{Regexp.escape(MEI)}/i },
           "no confirmation for the refused booking (#{after.size - before} new mails overall)")
  end
end

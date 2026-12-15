# frozen_string_literal: true

require "tmpdir"

RSpec.describe Desk::Mail::FileSink do
  it "writes one multipart .eml per booking, replacing it on retry" do
    Dir.mktmpdir do |dir|
      sink = described_class.new(dir:)
      message = Hanami.app["mailers.booking_confirmed"].prepare(
        booking: Data.define(:id).new(7),
        user: Data.define(:name, :email).new("Ken", "ken@example.test"),
        workshop: Data.define(:title, :starts_at).new("Clinic", Time.utc(2031, 1, 1))
      )
      2.times { expect(sink.call(message)).to be_success }

      expect(Dir.children(dir)).to eq(["booking-7.eml"])
      eml = File.read(File.join(dir, "booking-7.eml"))
      expect(eml).to include("X-Booking-Id: 7", "multipart/alternative", "Subject: Booking confirmed: Clinic")
    end
  end
end

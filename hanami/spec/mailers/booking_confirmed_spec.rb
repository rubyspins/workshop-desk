# frozen_string_literal: true

RSpec.describe Desk::Mailers::BookingConfirmed, :mailers do
  subject(:mailer) { Hanami.app["mailers.booking_confirmed"] }

  let(:user) { Data.define(:name, :email).new("Mei", "mei@example.test") }
  let(:workshop) { Data.define(:title, :starts_at).new("将棋入門", Time.utc(2031, 1, 1, 10)) }
  let(:booking) { Data.define(:id).new(42) }

  it "renders text and HTML with the booking header" do
    result = mailer.deliver(booking:, user:, workshop:)

    expect(result).to be_success
    expect(result.message.subject).to eq("Booking confirmed: 将棋入門")
    expect(result.message.headers["X-Booking-Id"]).to eq("42")
    expect(result.message.text_body).to include("2031-01-01 10:00 UTC")
    expect(result.message.html_body).to include("<strong>将棋入門</strong>")
  end
end

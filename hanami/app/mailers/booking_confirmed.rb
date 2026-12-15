# frozen_string_literal: true

module Desk
  module Mailers
    class BookingConfirmed < Desk::Mailer
      from "Workshop Desk <desk@example.test>"
      to { |user:| "#{user.name} <#{user.email}>" }
      subject { |workshop:| "Booking confirmed: #{workshop.title}" }
      header("X-Booking-Id") { |booking:| booking.id.to_s }

      expose :booking, :user, :workshop
      expose(:starts) { |workshop:| workshop.starts_at.utc.strftime("%Y-%m-%d %H:%M UTC") }
    end
  end
end

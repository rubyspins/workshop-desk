# frozen_string_literal: true

RSpec.describe Desk::Bookings::Book, :db do
  subject(:book) { Hanami.app["bookings.book"] }

  it "books the last seat once, then reports sold out and already booked" do
    workshop = create_workshop(capacity: 1)
    first = create_user
    second = create_user

    expect(book.call(workshop_id: workshop.id, user_id: first.id)).to be_success
    expect(book.call(workshop_id: workshop.id, user_id: second.id)).to be_failure(:sold_out)
    expect(book.call(workshop_id: workshop.id, user_id: first.id)).to be_failure(:already_booked)
  end

  it "writes the pending confirmation with the booking" do
    workshop = create_workshop
    booking = book.call(workshop_id: workshop.id, user_id: create_user.id).value!
    expect(relation(:confirmations).where(booking_id: booking.id).one[:status]).to eq("pending")
  end

  it "refuses past and canceled workshops" do
    past = create_workshop(starts_at: Time.now.utc - 3600)
    canceled = create_workshop(canceled_at: Time.now.utc)
    user = create_user
    expect(book.call(workshop_id: past.id, user_id: user.id)).to be_failure(:not_bookable)
    expect(book.call(workshop_id: canceled.id, user_id: user.id)).to be_failure(:not_bookable)
    expect(book.call(workshop_id: 999_999, user_id: user.id)).to be_failure(:not_found)
  end
end

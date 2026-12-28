# frozen_string_literal: true

RSpec.describe Desk::Workshops::Save, :db do
  subject(:save) { Hanami.app["workshops.save"] }

  it "refuses a capacity below the seats already booked" do
    workshop = create_workshop(capacity: 2)
    2.times { Hanami.app["bookings.book"].call(workshop_id: workshop.id, user_id: create_user.id) }

    result = save.call({ title: "Kifu Reading", starts_at: "2031-01-01T10:00", capacity: "1" }, id: workshop.id)
    expect(result).to be_failure
    expect(result.failure[1]).to include("Capacity cannot be below the 2 seats already booked")
  end

  it "parses UTC form times" do
    workshop = save.call({ title: "Tsume", starts_at: "2031-01-01T10:30", capacity: "4" }).value!
    expect(workshop.starts_at).to eq(Time.utc(2031, 1, 1, 10, 30))
  end
end

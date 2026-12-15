# frozen_string_literal: true

RSpec.describe "Live seats", type: :request do
  it "accepts a missing or same-host Origin and refuses another host" do
    seats = Desk::Live::Seats
    expect(seats.allowed_origin?(nil, "example.test")).to be(true)
    expect(seats.allowed_origin?("http://example.test:4103", "example.test")).to be(true)
    expect(seats.allowed_origin?("http://evil.example", "example.test")).to be(false)
  end

  it "refuses a plain GET, a cross-origin upgrade and an unknown workshop before upgrading" do
    workshop = create_workshop
    get "/workshops/#{workshop.id}/live"
    expect(last_response.status).to eq(400)
    get "/workshops/#{workshop.id}/live", {}, "HTTP_ORIGIN" => "http://evil.example"
    expect(last_response.status).to eq(403)
    get "/workshops/999999/live"
    expect(last_response.status).to eq(404)
  end
end

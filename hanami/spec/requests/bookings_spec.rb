# frozen_string_literal: true

RSpec.describe "Bookings", type: :request do
  let(:member) { create_user }

  it "books a seat, lists it and cancels it" do
    workshop = create_workshop(capacity: 1)
    sign_in member

    post "/workshops/#{workshop.id}/bookings"
    expect(last_response.status).to eq(303)
    get "/bookings"
    expect(last_response.body).to include("Kifu Reading")
    booking_id = last_response.body[%r{/bookings/(\d+)/cancel}, 1]

    post "/bookings/#{booking_id}/cancel"
    expect(last_response.status).to eq(303)
    get "/workshops/#{workshop.id}"
    expect(last_response.body).to include("Remaining seats: 1")
  end

  JSON_POST = { "CONTENT_TYPE" => "application/json" }.freeze

  it "answers the JSON API with 201, 409 and an ETag" do
    workshop = create_workshop(capacity: 1)
    sign_in member

    post "/api/workshops/#{workshop.id}/bookings", "", JSON_POST
    expect(last_response.status).to eq(201)
    post "/api/workshops/#{workshop.id}/bookings", "", JSON_POST
    expect(last_response.status).to eq(409)
    expect(JSON.parse(last_response.body)).to eq("error" => "already_booked")

    get "/api/workshops/#{workshop.id}"
    etag = last_response.headers["ETag"]
    expect(JSON.parse(last_response.body)).to include("remaining" => 0)
    get "/api/workshops/#{workshop.id}", {}, "HTTP_IF_NONE_MATCH" => etag
    expect(last_response.status).to eq(304)
  end

  it "answers 401 to a signed-out API write and 400 to malformed JSON" do
    workshop = create_workshop
    post "/api/workshops/#{workshop.id}/bookings", "", JSON_POST
    expect(last_response.status).to eq(401)

    sign_in member
    post "/api/workshops/#{workshop.id}/bookings", "{oops", "CONTENT_TYPE" => "application/json"
    expect(last_response.status).to eq(400)
    expect(JSON.parse(last_response.body)).to eq("error" => "bad_request")
  end
end

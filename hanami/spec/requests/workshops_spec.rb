# frozen_string_literal: true

RSpec.describe "Workshops", type: :request do
  let(:organizer) { create_user(role: "organizer") }

  it "lists workshops with remaining seats and searches titles" do
    create_workshop(title: "Endgame Drills", capacity: 3)
    create_workshop(title: "Opening Ideas")

    get "/workshops", q: "endgame"
    expect(last_response.status).to eq(200)
    expect(last_response.body).to include("Endgame Drills", "3 of 3 seats left")
    expect(last_response.body).not_to include("Opening Ideas")
  end

  it "escapes titles" do
    create_workshop(title: "<script>x</script>")
    get "/workshops"
    expect(last_response.body).to include("&lt;script&gt;x&lt;/script&gt;")
  end

  it "answers 404 for a missing workshop" do
    get "/workshops/999999"
    expect(last_response.status).to eq(404)
  end

  it "sends a signed-out organizer route to the login page and refuses members" do
    get "/workshops/new"
    expect(last_response.status).to eq(303)
    expect(last_response.headers["Location"]).to end_with("/login")

    sign_in create_user
    get "/workshops/new"
    expect(last_response.status).to eq(403)
  end

  it "creates a workshop and re-renders invalid input with 422" do
    sign_in organizer
    post "/workshops", title: "", starts_at: "soon", capacity: "0"
    expect(last_response.status).to eq(422)
    expect(last_response.body).to include("Title is required", "Capacity must be a whole number")

    post "/workshops", title: "Castle Building", starts_at: "2031-01-02T10:00", capacity: "5"
    expect(last_response.status).to eq(303)
    get last_response.headers["Location"]
    expect(last_response.body).to include("Castle Building", "Remaining seats: 5")
  end

  it "rejects a non-image poster" do
    sign_in organizer
    poster = Rack::Test::UploadedFile.new(StringIO.new("plain text"), "image/png", original_filename: "x.png")
    post "/workshops", title: "Poster Test", starts_at: "2031-01-02T10:00", capacity: "5", poster: poster
    expect(last_response.status).to eq(422)
    expect(last_response.body).to include("PNG or JPEG")
  end

  it "rotates the session cookie on login" do
    get "/login"
    before = rack_mock_session.cookie_jar["desk.session"]
    sign_in organizer
    expect(rack_mock_session.cookie_jar["desk.session"]).not_to eq(before)
  end
end

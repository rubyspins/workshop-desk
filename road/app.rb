# Workshop Desk on Road: routes, sessions, CSRF and views. Literal requires only, so the
# same files run on CRuby (Rack) and compile into a native binary with road-build.
# Every entry point (server.rb, config.ru, the test) loads this file first: text files
# such as the seed read as UTF-8 even with no locale (Road #11). Natively strings are bytes.
Encoding.default_external = Encoding::UTF_8 if RUBY_ENGINE != "spinel"
require "road"
require "road/server_sessions"
require "road/sqlite_sessions"
require "road/conditional_get"
require "road/websocket"
require_relative "desk"
require_relative "views"

# Live seat counts (contract: "Live seats"). Each socket subscribes to its workshop's
# channel; a booking, cancellation or edit broadcasts the new count with Road.broadcast,
# which reaches sockets in every worker of the native server. Under Rack, Puma's workers
# are separate processes the broadcast does not cross, so there each socket checks the
# count once a second instead (socket.every).
class LiveSeats
  def initialize(id)
    @id = id
    @last_text = ""
  end

  def opened(conn)
    if RUBY_ENGINE == "spinel"
      conn.subscribe(LiveSeats.channel(@id))
    else
      conn.every(LiveSeats.tick_seconds) # the tick alone, so it knows every count this socket was sent
    end
    send_count(conn)
  end

  def received(_conn, _message) = nil
  def closed(_conn) = nil
  def tick(conn) = send_count(conn)

  # The count is read (and the reader released) before the socket is written to. A
  # database error skips this tick; the next one reads again.
  def send_count(conn)
    text = LiveSeats.message(@id)
    return if text == @last_text
    @last_text = text
    conn.send_text(text)
  rescue Spinoff::SQLiteError => e
    warn "live seats #{@id}: #{e.message}"
  end

  def self.channel(id) = "seats:#{id}"

  # How often a Rack socket rereads its count: 1 s, LIVE_SEATS_TICK in tests.
  def self.tick_seconds = ENV.fetch("LIVE_SEATS_TICK", "1.0").to_f

  # Read through LiveReader, never Desk.db: ticks run on socket threads under Puma.
  def self.message(id) = JSON.generate({"workshop_id" => id, "remaining" => LiveReader.remaining(id)})

  def self.changed(id) = Road.broadcast(channel(id), message(id))
end

class DeskApp < Road
  # Resolved when a process first opens it, so a test can still choose the file (Road #7).
  SESSIONS = Road::SQLiteSessions.new { Desk.path }
  STORE = server_sessions SESSIONS, max_age: 14 * 24 * 3600, secure: ENV["COOKIE_SECURE"] == "1"
  JSON_UNSAFE = ["POST", "PUT", "PATCH", "DELETE"]

  default_headers "x-frame-options" => "DENY", "x-content-type-options" => "nosniff",
                  "referrer-policy" => "same-origin"
  log_requests

  # API writes need a signed-in session before CSRF is checked, so a stranger gets 401.
  before "/api" do
    halt 401, {error: "unauthorized"} if JSON_UNSAFE.include?(request_method) && session_account.empty?
  end
  csrf_protection

  # Helpers (class methods: Road route blocks run with self = the app class).
  def self.current_user
    account = session_account
    account.empty? ? nil : Users.find(account.to_i)
  end

  def self.page(title, user)
    html Views.layout(title: title, user: user, csrf: csrf_tag) { yield }
  end

  def self.require_user!
    user = current_user
    redirect "/login", 303 if user.nil?
    user
  end

  def self.require_organizer!
    user = require_user!
    unless user["role"] == "organizer"
      status 403
      page("Forbidden", user) { Views.message(heading: "Forbidden", text: "Only organizers can do that.") }
      halt
    end
    user
  end

  def self.page_number
    text = query["page"].to_s
    text.match?(/\A\d{1,6}\z/) && text.to_i > 0 ? text.to_i : 1
  end

  def self.show_workshop(workshop, user, error)
    page(workshop["title"], user) do
      Views.workshops_show(workshop: workshop, remaining: Workshops.remaining(workshop), user: user,
                           csrf: csrf_tag, error: error)
    end
  end

  def self.workshop_form(heading, action, values, errors, user)
    page(heading, user) { Views.workshops_form(action: action, heading: heading, values: values, errors: errors, csrf: csrf_tag) }
  end

  # Operations
  get "/up" do
    {status: "ok"}
  end

  get "/ready" do
    if Desk.schema_version == Desk.latest_version
      {status: "ready"}
    else
      status 503
      {status: "migrations pending"}
    end
  end

  get "/" do
    redirect "/workshops"
  end

  # Sign in and out
  get "/login" do
    page("Sign in", nil) { Views.login(csrf: csrf_tag, email: "", error: nil) }
  end

  post "/login" do
    user = Users.authenticate(form["email"], form["password"])
    if user
      login_session(user["id"].to_s)
      redirect "/workshops", 303
    end
    status 422
    page("Sign in", nil) { Views.login(csrf: csrf_tag, email: form["email"].to_s, error: "Wrong email or password.") }
  end

  post "/logout" do
    logout_session
    redirect "/workshops", 303
  end

  # Workshops
  on "/workshops" do
    get "" do
      q = query["q"].to_s.strip
      number = page_number
      rows = Workshops.page(q, number)
      more = rows.length > Workshops::PER_PAGE
      rows = rows.first(Workshops::PER_PAGE)
      page("Workshops", current_user) { Views.workshops_index(workshops: rows, q: q, page: number, more: more) }
    end

    get "/new" do
      user = require_organizer!
      workshop_form("New workshop", "/workshops", {"title" => "", "starts_at" => "", "capacity" => "10"}, [], user)
    end

    post "", max_body: Workshops::MAX_FORM do
      user = require_organizer!
      attrs, errors = Workshops.validate(form, upload("poster"), 0)
      unless errors.empty?
        status 422
        workshop_form("New workshop", "/workshops", form, errors, user)
        halt
      end
      id = Workshops.create(attrs, upload("poster"))
      redirect "/workshops/#{id}", 303
    end

    get "/:id(int)" do |id|
      workshop = Workshops.find(id)
      not_found! if workshop.nil?
      show_workshop(workshop, current_user, nil)
    end

    # Cross-site WebSocket hijacking: a browser always sends Origin, so one naming another
    # host is refused before the upgrade.
    get "/:id(int)/live" do |id|
      origin = header("origin").to_s
      halt 403, "Cross-origin WebSocket refused" if !origin.empty? && Desk.origin_host(origin) != host
      not_found! if Workshops.find(id).nil?
      websocket(LiveSeats.new(id))
    end

    get "/:id(int)/poster" do |id|
      workshop = Workshops.find(id)
      not_found! if workshop.nil? || workshop["poster"].nil?
      send_file(Workshops.poster_dir, workshop["poster"], "public, max-age=3600")
    end

    get "/:id(int)/edit" do |id|
      user = require_organizer!
      workshop = Workshops.find(id)
      not_found! if workshop.nil?
      values = {"title" => workshop["title"], "starts_at" => Desk.form_time(workshop["starts_at"]),
                "capacity" => workshop["capacity"].to_s}
      workshop_form("Edit workshop", "/workshops/#{id}", values, [], user)
    end

    # Forms can only POST, and Road has no method override, so the update is a POST.
    post "/:id(int)", max_body: Workshops::MAX_FORM do |id|
      user = require_organizer!
      workshop = Workshops.find(id)
      not_found! if workshop.nil?
      attrs, errors = Workshops.validate(form, upload("poster"), Workshops.booked(id))
      unless errors.empty?
        status 422
        workshop_form("Edit workshop", "/workshops/#{id}", form, errors, user)
        halt
      end
      Workshops.update(id, attrs, upload("poster"))
      LiveSeats.changed(id)
      redirect "/workshops/#{id}", 303
    end

    post "/:id(int)/cancel" do |id|
      require_organizer!
      not_found! if Workshops.find(id).nil?
      Workshops.cancel(id)
      LiveSeats.changed(id)
      redirect "/workshops/#{id}", 303
    end

    post "/:id(int)/bookings" do |id|
      user = require_user!
      halt 403, "Organizers do not book seats" unless user["role"] == "member"
      begin
        Bookings.book(id, user["id"])
        LiveSeats.changed(id)
        redirect "/bookings", 303
      rescue Bookings::Refused => e
        workshop = Workshops.find(id)
        not_found! if workshop.nil?
        status e.status
        show_workshop(workshop, user, Bookings.message(e.code))
      end
    end
  end

  # My bookings
  get "/bookings" do
    user = require_user!
    page("My Bookings", user) { Views.bookings_index(bookings: Bookings.for_user(user["id"]), csrf: csrf_tag) }
  end

  post "/bookings/:id(int)/cancel" do |id|
    user = require_user!
    booking = Bookings.find(id)
    not_found! if booking.nil?
    if booking["user_id"] != user["id"]
      status 403
      page("Forbidden", user) { Views.message(heading: "Forbidden", text: "That booking is not yours.") }
      halt
    end
    Bookings.cancel(id)
    LiveSeats.changed(booking["workshop_id"])
    redirect "/bookings", 303
  end

  # JSON API
  on "/api" do
    get "/workshops/:id(int)" do |id|
      workshop = Workshops.find(id)
      halt 404, {error: "not_found"} if workshop.nil?
      data = Workshops.api_json(workshop)
      set_header "cache-control", "private, max-age=0"
      etag "workshop-#{id}-#{workshop["updated_at"].delete(" :.-")}-#{data["remaining"]}-v1"
      data
    end

    post "/workshops/:id(int)/bookings" do |id|
      user = current_user
      halt 403, {error: "forbidden"} unless user["role"] == "member"
      if body.strip != "" && header("content-type").to_s.start_with?("application/json")
        begin
          JSON.parse(body)
        rescue JSON::ParserError
          halt 400, {error: "bad_request"}
        end
      end
      begin
        booking = Bookings.book(id, user["id"])
        LiveSeats.changed(id)
        status 201
        {id: booking}
      rescue Bookings::Refused => e
        halt e.status, {error: e.code}
      end
    end

    delete "/bookings/:id(int)" do |id|
      user = current_user
      booking = Bookings.find(id)
      halt 404, {error: "not_found"} if booking.nil?
      halt 403, {error: "forbidden"} if booking["user_id"] != user["id"]
      Bookings.cancel(id)
      LiveSeats.changed(booking["workshop_id"])
      status 204
      text ""
    end
  end

  get "/__test__/boom" do
    not_found! unless Desk.test_routes?
    raise "boom: a deliberate unhandled error"
  end

  not_found do
    if path.start_with?("/api/")
      {error: "not_found"}
    else
      page("Not found", nil) { Views.message(heading: "Not found", text: "There is nothing at this address.") }
    end
  end

  error do |_e|
    if path.start_with?("/api/")
      {error: "internal"}
    else
      html Views.layout(title: "Error", user: nil, csrf: "") { Views.message(heading: "Something went wrong", text: "The error was logged. Please try again.") }
    end
  end
end

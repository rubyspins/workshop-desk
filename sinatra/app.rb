# Workshop Desk on Sinatra: a modular Sinatra::Base app with helpers, ERB views,
# Sequel models and Rack middleware for sessions and CSRF.
require "sinatra/base"
require "sinatra/json"
require "rack/session"
require "rack/protection"
require "json"
require_relative "lib/models"
require_relative "lib/live"

class DeskApp < Sinatra::Base
  set :root, __dir__
  set :environment, ENV.fetch("APP_ENV", "development").to_sym
  set :method_override, true
  set :show_exceptions, false
  set :raise_errors, false
  set :dump_errors, !Desk.production?
  enable :logging
  set :erb, escape_html: true # Erubi escapes <%= %>; <%== %> is raw

  use Rack::Session::Cookie, key: "desk.session", secret: ENV.fetch("SECRET_KEY_BASE"),
                             same_site: :lax, httponly: true, secure: ENV["COOKIE_SECURE"] == "1"
  # A signed-out API write must reach its route to get a 401, so CSRF lets it through.
  use Rack::Protection::AuthenticityToken,
      allow_if: ->(env) { env["PATH_INFO"].start_with?("/api/") && Rack::Request.new(env).session["user_id"].nil? }

  helpers do
    def current_user
      return @current_user if defined?(@current_user)
      @current_user = session["user_id"] && User[session["user_id"]]
    end

    def csrf_token = Rack::Protection::AuthenticityToken.token(session)
    def csrf_tag = %(<input type="hidden" name="authenticity_token" value="#{csrf_token}">)
    def h(text) = Rack::Utils.escape_html(text.to_s)
    def api? = request.path_info.start_with?("/api/")

    def require_user!
      redirect "/login", 303 unless current_user
      current_user
    end

    def require_organizer!
      user = require_user!
      halt 403, erb(:message, locals: {heading: "Forbidden", text: "Only organizers can do that."}) unless user.organizer?
      user
    end

    def api_error(status, code) = halt(status, json(error: code))

    def find_workshop!(id)
      Workshop[id.to_i] || not_found
    end
  end

  get("/up") { json status: "ok" }
  get "/ready" do
    next json(status: "ready") if Sequel::Migrator.is_current?(DB, MIGRATIONS)
    status 503
    json status: "migrations pending"
  end
  get("/") { redirect "/workshops" }

  get "/login" do
    erb :login, locals: {email: "", error: nil}
  end

  post "/login" do
    if (user = User.authenticate(params["email"], params["password"]))
      env["rack.session.options"][:renew] = true # a new session id for the signed-in user
      session.clear
      session["user_id"] = user.id
      redirect "/workshops", 303
    end
    status 422
    erb :login, locals: {email: params["email"].to_s, error: "Wrong email or password."}
  end

  post "/logout" do
    session.clear
    redirect "/workshops", 303
  end

  get "/workshops" do
    q = params["q"].to_s.strip
    number = [params["page"].to_i, 1].max
    page = Workshop.search(q).with_remaining.order(:starts_at, :id).paginate(number, Workshop::PER_PAGE)
    erb :"workshops/index", locals: {workshops: page.all, q: q, page: page}
  end

  get "/workshops/new" do
    require_organizer!
    erb :"workshops/form", locals: {workshop: Workshop.new(capacity: 10), action: "/workshops", heading: "New workshop"}
  end

  post "/workshops" do
    require_organizer!
    workshop = Workshop.new.assign(params)
    if workshop.valid?
      workshop.save
      redirect "/workshops/#{workshop.id}", 303
    end
    status 422
    erb :"workshops/form", locals: {workshop: workshop, action: "/workshops", heading: "New workshop"}
  end

  get "/workshops/:id" do
    pass unless params["id"].match?(/\A\d+\z/)
    erb :"workshops/show", locals: {workshop: find_workshop!(params["id"]), error: nil}
  end

  # Upgrades to a WebSocket; cross-origin upgrades are refused first (cross-site
  # WebSocket hijacking).
  get "/workshops/:id/live" do
    halt 403, "Cross-origin WebSocket refused" unless LiveSeats.allowed_origin?(request.env["HTTP_ORIGIN"], request.host)
    workshop = find_workshop!(params["id"])
    halt 400, "WebSocket upgrade required" unless Faye::WebSocket.websocket?(request.env)
    LiveSeats.open(request.env, workshop.id)
  end

  get "/workshops/:id/poster" do
    workshop = find_workshop!(params["id"])
    not_found unless workshop.poster
    cache_control :public, max_age: 3600
    send_file workshop.poster_path, type: workshop.poster.end_with?(".png") ? "image/png" : "image/jpeg"
  end

  get "/workshops/:id/edit" do
    require_organizer!
    erb :"workshops/form", locals: {workshop: find_workshop!(params["id"]), action: "/workshops/#{params["id"]}", heading: "Edit workshop"}
  end

  patch "/workshops/:id" do
    require_organizer!
    workshop = find_workshop!(params["id"]).assign(params)
    if workshop.valid?
      workshop.save
      redirect "/workshops/#{workshop.id}", 303
    end
    status 422
    erb :"workshops/form", locals: {workshop: workshop, action: "/workshops/#{workshop.id}", heading: "Edit workshop"}
  end

  post "/workshops/:id/cancel" do
    require_organizer!
    find_workshop!(params["id"]).update(canceled_at: Time.now.utc)
    redirect "/workshops/#{params["id"]}", 303
  end

  post "/workshops/:id/bookings" do
    user = require_user!
    halt 403 unless user.member?
    workshop = find_workshop!(params["id"])
    begin
      Booking.book!(workshop.id, user)
      redirect "/bookings", 303
    rescue Booking::Refused => e
      status e.status
      erb :"workshops/show", locals: {workshop: workshop, error: Booking::MESSAGES[e.code]}
    end
  end

  get "/bookings" do
    user = require_user!
    bookings = user.bookings_dataset.eager(:workshop).all.sort_by { |b| [b.workshop.starts_at, b.id] }
    erb :"bookings/index", locals: {bookings: bookings}
  end

  post "/bookings/:id/cancel" do
    user = require_user!
    booking = Booking[params["id"].to_i] || not_found
    halt 403, erb(:message, locals: {heading: "Forbidden", text: "That booking is not yours."}) if booking.user_id != user.id
    booking.destroy
    redirect "/bookings", 303
  end

  # JSON API
  get "/api/workshops/:id" do
    workshop = Workshop[params["id"].to_i] or api_error(404, "not_found")
    data = {id: workshop.id, title: workshop.title, starts_at: workshop.starts_at.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
            capacity: workshop.capacity, remaining: workshop.remaining, room: workshop.room}
    cache_control :private, max_age: 0
    etag "workshop-#{workshop.id}-#{workshop.updated_at.to_f}-#{data[:remaining]}-v1"
    json data
  end

  post "/api/workshops/:id/bookings" do
    user = current_user or api_error(401, "unauthorized")
    api_error(403, "forbidden") unless user.member?
    body = request.body.read
    if !body.strip.empty? && request.media_type == "application/json"
      begin
        JSON.parse(body)
      rescue JSON::ParserError
        api_error(400, "bad_request")
      end
    end
    booking = Booking.book!(params["id"].to_i, user)
    status 201
    json id: booking.id
  rescue Booking::Refused => e
    api_error(e.status, e.code)
  end

  delete "/api/bookings/:id" do
    user = current_user or api_error(401, "unauthorized")
    booking = Booking[params["id"].to_i] or api_error(404, "not_found")
    api_error(403, "forbidden") if booking.user_id != user.id
    booking.destroy
    status 204
    ""
  end

  get "/__test__/boom" do
    pass if Desk.production? && ENV["WORKSHOP_TEST_ROUTES"] != "1"
    raise "boom: a deliberate unhandled error"
  end

  not_found do
    if api?
      content_type :json
      JSON.generate(error: "not_found")
    else
      erb :message, locals: {heading: "Not found", text: "There is nothing at this address."}
    end
  end

  error do
    if api?
      json error: "internal"
    else
      erb :message, locals: {heading: "Something went wrong", text: "The error was logged. Please try again."}
    end
  end
end

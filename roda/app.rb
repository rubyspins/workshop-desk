# Workshop Desk on Roda: one routing tree, focused plugins, Sequel datasets.
require "roda"
require "rack/method_override"
require_relative "lib/desk"
require_relative "lib/live"

class App < Roda
  use Rack::MethodOverride

  plugin :common_logger, $stdout
  plugin :default_headers, "x-frame-options" => "DENY", "x-content-type-options" => "nosniff",
                           "referrer-policy" => "same-origin", "content-type" => "text/html; charset=utf-8"
  plugin :sessions, secret: ENV.fetch("SECRET_KEY_BASE"), key: "desk.session",
                    cookie_options: {secure: ENV["COOKIE_SECURE"] == "1", same_site: :lax, httponly: true}
  # One token per session (not per form action), so a page's token also works in the
  # X-CSRF-Token header of JSON writes.
  plugin :route_csrf, require_request_specific_tokens: false, check_header: true, csrf_failure: :empty_403
  plugin :render, escape: true, layout: "layout"
  plugin :part
  plugin :all_verbs
  plugin :halt
  plugin :json, content_type: "application/json"
  plugin :json_parser, content_type_regexp: /\Aapplication\/json\b/i, error_handler: ->(r) { r.halt [400, {"content-type" => "application/json"}, ['{"error":"bad_request"}']] }
  plugin :caching
  plugin :typecast_params
  plugin :request_headers
  plugin :status_handler

  status_handler(404) do
    if request.path.start_with?("/api/")
      response["content-type"] = "application/json"
      '{"error":"not_found"}'
    else
      view("message", locals: {heading: "Not found", text: "There is nothing at this address."})
    end
  end

  plugin :error_handler do |e|
    $stderr.puts "#{e.class}: #{e.message}"
    $stderr.puts e.backtrace.first(5) unless Desk.production?
    if request.path.start_with?("/api/")
      response["content-type"] = "application/json"
      '{"error":"internal"}'
    else
      view("message", locals: {heading: "Something went wrong", text: "The error was logged. Please try again."})
    end
  end

  def current_user
    return @current_user if defined?(@current_user)
    @current_user = session["user_id"] && Users.find(session["user_id"])
  end

  def require_user!
    current_user or request.redirect("/login", 303)
  end

  def require_organizer!
    user = require_user!
    return user if user[:role] == "organizer"
    response.status = 403
    request.halt view("message", locals: {heading: "Forbidden", text: "Only organizers can do that."})
  end

  def api_error(status, code) = request.halt(status, {error: code})

  def workshop_form(heading, action, values, errors)
    view("workshops/form", locals: {heading: heading, action: action, values: values, errors: errors})
  end

  def show_workshop(workshop, error = nil)
    view("workshops/show", locals: {workshop: workshop, remaining: Workshops.remaining(workshop), error: error})
  end

  route do |r|
    r.get("up") { {status: "ok"} }
    r.get("ready") do
      next {status: "ready"} if Desk.schema_current?
      response.status = 503
      {status: "migrations pending"}
    end

    r.root { r.redirect "/workshops" }

    r.is "login" do
      r.get { view("login", locals: {email: "", error: nil}) }
      r.post do
        check_csrf!
        if (user = Users.authenticate(r.params["email"], r.params["password"]))
          session.clear # a new session for the signed-in user
          session["user_id"] = user[:id]
          r.redirect "/workshops", 303
        end
        response.status = 422
        view("login", locals: {email: r.params["email"].to_s, error: "Wrong email or password."})
      end
    end

    r.post "logout" do
      check_csrf!
      clear_session
      r.redirect "/workshops", 303
    end

    r.on "workshops" do
      r.is do
        r.get do
          q = typecast_params.str("q").to_s.strip
          page = Workshops.page(q, [typecast_params.pos_int("page") || 1, 1].max)
          view("workshops/index", locals: {workshops: page.all, q: q, page: page})
        end
        r.post do
          check_csrf!
          require_organizer!
          attrs, errors = Workshops.validate(r.params, r.params["poster"].is_a?(Hash) ? r.params["poster"] : nil, 0)
          unless errors.empty?
            response.status = 422
            next workshop_form("New workshop", "/workshops", r.params, errors)
          end
          r.redirect "/workshops/#{Workshops.create(attrs, r.params["poster"])}", 303
        end
      end

      r.get "new" do
        require_organizer!
        workshop_form("New workshop", "/workshops", {"capacity" => "10"}, [])
      end

      r.on Integer do |id|
        workshop = Workshops.find(id) or next

        r.is do
          r.get { show_workshop(workshop) }
          r.patch do
            check_csrf!
            require_organizer!
            poster = r.params["poster"].is_a?(Hash) ? r.params["poster"] : nil
            attrs, errors = Workshops.validate(r.params, poster, Workshops.booked(id))
            unless errors.empty?
              response.status = 422
              next workshop_form("Edit workshop", "/workshops/#{id}", r.params, errors)
            end
            Workshops.update(id, attrs, poster)
            r.redirect "/workshops/#{id}", 303
          end
        end

        # Upgrades to a WebSocket; cross-origin upgrades are refused first (cross-site
        # WebSocket hijacking), and an unknown workshop never gets here (404).
        r.get "live" do
          unless LiveSeats.allowed_origin?(r.env["HTTP_ORIGIN"], r.host)
            r.halt [403, {"content-type" => "text/plain"}, ["Cross-origin WebSocket refused"]]
          end
          unless Faye::WebSocket.websocket?(r.env)
            r.halt [400, {"content-type" => "text/plain"}, ["WebSocket upgrade required"]]
          end
          r.halt LiveSeats.open(r.env, id)
        end

        r.get "poster" do
          next unless workshop[:poster]
          response["cache-control"] = "public, max-age=3600"
          response["content-type"] = workshop[:poster].end_with?(".png") ? "image/png" : "image/jpeg"
          File.binread(File.join(Workshops.poster_dir, workshop[:poster]))
        end

        r.get "edit" do
          require_organizer!
          workshop_form("Edit workshop", "/workshops/#{id}",
                        {"title" => workshop[:title], "starts_at" => workshop[:starts_at].strftime("%Y-%m-%dT%H:%M"),
                         "capacity" => workshop[:capacity].to_s}, [])
        end

        r.post "cancel" do
          check_csrf!
          require_organizer!
          Workshops.cancel(id)
          r.redirect "/workshops/#{id}", 303
        end

        r.post "bookings" do
          check_csrf!
          user = require_user!
          r.halt 403 unless user[:role] == "member"
          Bookings.book(id, user[:id])
          r.redirect "/bookings", 303
        rescue Bookings::Refused => e
          response.status = e.status
          show_workshop(workshop, Bookings::MESSAGES.fetch(e.code))
        end
      end
    end

    r.on "bookings" do
      r.get true do
        user = require_user!
        view("bookings/index", locals: {bookings: Bookings.for_user(user[:id])})
      end

      r.post Integer, "cancel" do |id|
        check_csrf!
        user = require_user!
        booking = Bookings.find(id) or next
        if booking[:user_id] != user[:id]
          response.status = 403
          next view("message", locals: {heading: "Forbidden", text: "That booking is not yours."})
        end
        Bookings.cancel(id)
        r.redirect "/bookings", 303
      end
    end

    r.on "api" do
      r.get "workshops", Integer do |id|
        workshop = Workshops.find(id) or api_error(404, "not_found")
        data = Workshops.api_json(workshop)
        response["cache-control"] = "private, max-age=0"
        r.etag "workshop-#{id}-#{workshop[:updated_at].to_f}-#{data[:remaining]}-v1"
        data
      end

      # Writes: a signed-in session first (401), then the CSRF header (403).
      user = current_user
      api_error(401, "unauthorized") if user.nil? && !r.get?
      check_csrf! unless r.get?

      r.post "workshops", Integer, "bookings" do |id|
        api_error(403, "forbidden") unless user[:role] == "member"
        r.POST # parse a JSON body now, so malformed JSON is a 400
        response.status = 201
        {id: Bookings.book(id, user[:id])}
      rescue Bookings::Refused => e
        api_error(e.status, e.code)
      end

      r.delete "bookings", Integer do |id|
        booking = Bookings.find(id) or api_error(404, "not_found")
        api_error(403, "forbidden") if booking[:user_id] != user[:id]
        Bookings.cancel(id)
        response.status = 204
        ""
      end
    end

    r.get "__test__", "boom" do
      next unless Desk.test_routes?
      raise "boom: a deliberate unhandled error"
    end
  end
end

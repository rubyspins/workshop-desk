# frozen_string_literal: true

module Desk
  class Routes < Hanami::Routes
    root to: "home.index"

    get "/up", to: "health.up"
    get "/ready", to: "health.ready"

    get "/login", to: "sessions.new", as: :login
    post "/login", to: "sessions.create"
    post "/logout", to: "sessions.destroy"

    get "/workshops", to: "workshops.index", as: :workshops
    get "/workshops/new", to: "workshops.new"
    post "/workshops", to: "workshops.create"
    get "/workshops/:id", to: "workshops.show", as: :workshop, constraints: { id: /\d+/ }
    get "/workshops/:id/edit", to: "workshops.edit"
    patch "/workshops/:id", to: "workshops.update"
    post "/workshops/:id", to: "workshops.update"
    get "/workshops/:id/poster", to: "workshops.poster"
    # A plain Rack endpoint: the WebSocket takes over the socket (app/live/seats.rb).
    get "/workshops/:id/live", to: ->(env) { Desk::Live::Seats.new.call(env) }, constraints: { id: /\d+/ }
    post "/workshops/:id/cancel", to: "workshops.cancel"
    post "/workshops/:id/bookings", to: "bookings.create"

    get "/bookings", to: "bookings.index", as: :bookings
    post "/bookings/:id/cancel", to: "bookings.cancel"

    scope "api" do
      get "/workshops/:id", to: "api.workshops.show"
      post "/workshops/:id/bookings", to: "api.bookings.create"
      delete "/bookings/:id", to: "api.bookings.destroy"
      get "/*path", to: "api.missing"
      post "/*path", to: "api.missing"
      delete "/*path", to: "api.missing"
    end

    get "/__test__/boom", to: "health.boom"
  end
end

# frozen_string_literal: true

require "faye/websocket"
require "json"
require "rack/request"
require "uri"

module Desk
  module Live
    # Live seat counts (contract: "Live seats") as a plain Rack endpoint mounted in the
    # routes: Hanami actions build a response object, while a WebSocket needs the raw
    # socket (rack.hijack), which faye-websocket takes. EventMachine's reactor thread runs
    # the socket from then on. Each socket polls its workshop's count every INTERVAL
    # seconds and sends it when it changes, so a booking made by any Puma worker, or any
    # other process, reaches every socket.
    class Seats
      INTERVAL = 0.5

      # A browser always sends Origin; a non-browser client may not.
      def self.allowed_origin?(origin, host)
        return true if origin.nil? || origin.empty?

        URI(origin).host == host
      rescue URI::InvalidURIError
        false
      end

      def call(env)
        request = Rack::Request.new(env)
        return text(403, "Cross-origin WebSocket refused") unless self.class.allowed_origin?(env["HTTP_ORIGIN"], request.host)

        id = env.dig("router.params", :id).to_i
        return text(404, "Not Found") unless repo.find(id)
        return text(400, "WebSocket upgrade required") unless Faye::WebSocket.websocket?(env)

        open(env, id)
      end

      private

      def repo = Hanami.app["repos.workshop_repo"]

      def text(status, body) = [status, { "content-type" => "text/plain" }, [body]]

      def open(env, id)
        ws = Faye::WebSocket.new(env, nil, ping: 25)
        last = nil
        timer = nil
        push = lambda do
          count = repo.find(id)&.remaining || 0
          next if count == last

          last = count
          ws.send(JSON.generate(workshop_id: id, remaining: count))
        end
        ws.on(:open) do
          push.call
          timer = EM.add_periodic_timer(INTERVAL) { push.call }
        end
        ws.on(:close) { timer&.cancel }
        ws.rack_response
      end
    end
  end
end

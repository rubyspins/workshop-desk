# Live seat counts (contract: "Live seats") over faye-websocket. Puma hands the socket
# over through rack.hijack, and EventMachine's reactor thread runs it from then on.
# Each socket polls its workshop's count every INTERVAL seconds and sends it when it
# changes, so a booking made by any Puma worker, or any other process, reaches every
# socket. One small read per socket per interval is the price of not having a broker.
require "faye/websocket"
require "json"
require "uri"

module LiveSeats
  INTERVAL = 0.5

  # A browser always sends Origin; a non-browser client may not.
  def self.allowed_origin?(origin, host)
    return true if origin.nil? || origin.empty?

    URI(origin).host == host
  rescue URI::InvalidURIError
    false
  end

  # The Rack response that hands the request's socket to Faye.
  def self.open(env, id)
    ws = Faye::WebSocket.new(env, nil, ping: 25)
    last = nil
    timer = nil
    push = lambda do
      workshop = Workshops.find(id)
      count = workshop ? Workshops.remaining(workshop) : 0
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

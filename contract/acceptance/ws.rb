# A minimal RFC 6455 client for the acceptance suite, stdlib only: the handshake, masked
# client frames, text/ping/pong/close, and reads with a deadline. Enough to test a server,
# not a general-purpose client.
require "socket"
require "uri"
require "json"
require "securerandom"
require "digest/sha1"

module Acceptance
  class WS
    GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
    Handshake = Struct.new(:status, :headers, :ws)

    # Opens path on base. Returns a Handshake: status (101 on success), response headers,
    # and the connected WS (nil unless 101).
    def self.open(base, path, origin: nil, headers: {}, upgrade: true)
      uri = URI(base)
      sock = TCPSocket.new(uri.host, uri.port)
      key = [SecureRandom.random_bytes(16)].pack("m0")
      lines = ["GET #{path} HTTP/1.1", "Host: #{uri.host}:#{uri.port}"]
      lines += ["Upgrade: websocket", "Connection: Upgrade", "Sec-WebSocket-Key: #{key}", "Sec-WebSocket-Version: 13"] if upgrade
      lines << "Origin: #{origin}" if origin
      headers.each { |k, v| lines << "#{k}: #{v}" }
      sock.write(lines.join("\r\n") + "\r\n\r\n")
      head = +""
      deadline = Time.now + 5
      until head.include?("\r\n\r\n")
        raise "handshake timed out: #{head.inspect}" if Time.now > deadline
        next unless IO.select([sock], nil, nil, 0.2)

        chunk = sock.read_nonblock(4096, exception: false)
        next if chunk == :wait_readable
        break if chunk.nil? # the server closed the connection

        head << chunk.b
      end
      raw_head, rest = head.split("\r\n\r\n", 2)
      status_line, *header_lines = raw_head.to_s.split("\r\n")
      status = status_line.to_s[%r{\AHTTP/1\.1 (\d{3})}, 1].to_i
      hdrs = header_lines.to_h do |l|
        k, v = l.split(":", 2)
        [k.to_s.downcase, v.to_s.strip]
      end
      unless status == 101
        sock.close
        return Handshake.new(status, hdrs, nil)
      end
      expected = [Digest::SHA1.digest(key + GUID)].pack("m0")
      raise "bad Sec-WebSocket-Accept #{hdrs["sec-websocket-accept"].inspect}" unless hdrs["sec-websocket-accept"] == expected

      Handshake.new(status, hdrs, new(sock, rest.to_s.b))
    end

    def initialize(sock, buffered)
      @sock = sock
      @buf = buffered
      @closed = false
      @pongs = []
    end

    attr_reader :pongs

    def closed? = @closed

    def send_text(text) = write_frame(1, text.b)
    def ping(payload = "hi") = write_frame(9, payload.b)

    def close
      write_frame(8, [1000].pack("n")) unless @closed
    rescue IOError, SystemCallError
      nil
    ensure
      @closed = true
      begin
        @sock.close
      rescue StandardError
        nil
      end
    end

    # The next text message, or nil when the deadline passes or the server closes.
    # Pings are answered; pongs are recorded.
    def read_text(timeout: 3)
      deadline = Time.now + timeout
      loop do
        frame = next_frame(deadline) or return nil
        opcode, payload = frame
        case opcode
        when 1 then return payload.force_encoding("UTF-8")
        when 8 then @closed = true
                    return nil
        when 9 then write_frame(10, payload)
        when 10 then @pongs << payload
        end
      end
    end

    # Waits for a pong (reading and discarding text frames meanwhile).
    def wait_pong(timeout: 3)
      deadline = Time.now + timeout
      until @pongs.any?
        frame = next_frame(deadline) or return false
        opcode, payload = frame
        @pongs << payload if opcode == 10
        write_frame(10, payload) if opcode == 9
        return false if opcode == 8
      end
      true
    end

    private

    def write_frame(opcode, payload)
      mask = SecureRandom.random_bytes(4)
      len = payload.bytesize
      head = [0x80 | opcode].pack("C")
      head << if len < 126 then [0x80 | len].pack("C")
              elsif len < 65_536 then [0x80 | 126, len].pack("Cn")
              else [0x80 | 127, 0, len].pack("CNN")
              end
      masked = payload.bytes.each_with_index.map { |b, i| b ^ mask.getbyte(i % 4) }.pack("C*")
      @sock.write(head + mask + masked)
    end

    def fill(n, deadline)
      while @buf.bytesize < n
        left = deadline - Time.now
        return false if left <= 0

        IO.select([@sock], nil, nil, [left, 0.2].min) or next
        chunk = @sock.read_nonblock(65_536, exception: false)
        next if chunk == :wait_readable
        return false if chunk.nil?

        @buf << chunk.b
      end
      true
    end

    def next_frame(deadline)
      return nil unless fill(2, deadline)

      b0, b1 = @buf.unpack("CC")
      opcode = b0 & 0x0f
      len = b1 & 0x7f
      offset = 2
      if len == 126
        return nil unless fill(4, deadline)

        len = @buf.byteslice(2, 2).unpack1("n")
        offset = 4
      elsif len == 127
        return nil unless fill(10, deadline)

        hi, lo = @buf.byteslice(2, 8).unpack("NN")
        len = (hi << 32) | lo
        offset = 10
      end
      masked = (b1 & 0x80) != 0
      offset += 4 if masked
      return nil unless fill(offset + len, deadline)

      payload = @buf.byteslice(offset, len)
      if masked
        key = @buf.byteslice(offset - 4, 4)
        payload = payload.bytes.each_with_index.map { |b, i| b ^ key.getbyte(i % 4) }.pack("C*")
      end
      @buf = @buf.byteslice(offset + len, @buf.bytesize) || "".b
      [opcode, payload.b]
    end
  end

  # Live seat counts over either protocol the contract allows: plain JSON frames at
  # /workshops/:id/live, or ActionCable (Rails) at /cable with SeatsChannel.
  class Live
    def self.cable? = APP == "rails"

    # Returns [status, Live or nil]. For ActionCable, status is 101 after a confirmed
    # subscription, 404 after a reject_subscription.
    def self.open(id, origin: nil)
      if cable?
        # ActionCable refuses a connection without Origin (stricter than the contract),
        # so the harness sends its own origin when the test gives none.
        hs = WS.open(BASE, "/cable", origin: origin || BASE)
        return [hs.status, nil] unless hs.ws

        live = new(hs.ws, true)
        identifier = JSON.generate(channel: "SeatsChannel", workshop_id: id)
        hs.ws.send_text(JSON.generate(command: "subscribe", identifier:))
        result = live.await_subscription
        return [result == :confirmed ? 101 : 404, if result == :confirmed
                                                    live
                                                  else
                                                    (hs.ws.close
                                                     nil)
                                                  end]
      end
      hs = WS.open(BASE, "/workshops/#{id}/live", origin:)
      [hs.status, hs.ws && new(hs.ws, false)]
    end

    def initialize(ws, cable)
      @ws = ws
      @cable = cable
      @early = []
    end

    attr_reader :ws

    def close = @ws.close

    # ActionCable: :confirmed or :rejected (welcome and pings are skipped; a seat message
    # that races ahead of the confirmation is kept for next_seats).
    def await_subscription(timeout: 5)
      deadline = Time.now + timeout
      while (text = @ws.read_text(timeout: [deadline - Time.now, 0.01].max))
        msg = JSON.parse(text)
        case msg["type"]
        when "confirm_subscription" then return :confirmed
        when "reject_subscription" then return :rejected
        when nil then @early << msg["message"] if msg["message"]
        end
      end
      :timeout
    end

    # The next seat message ({"workshop_id", "remaining"}), or nil on timeout.
    def next_seats(timeout: 3)
      return @early.shift if @early.any?

      deadline = Time.now + timeout
      while (left = deadline - Time.now) > 0
        text = @ws.read_text(timeout: left) or return nil
        msg = JSON.parse(text)
        if @cable
          next unless msg.key?("message") && msg["type"].nil?

          return msg["message"]
        end
        return msg
      end
      nil
    end

    # Reads seat messages until one has remaining == n; returns it, or nil on timeout.
    def await_remaining(n, timeout: 2.5)
      deadline = Time.now + timeout
      while (left = deadline - Time.now) > 0
        msg = next_seats(timeout: left) or return nil
        return msg if msg["remaining"] == n
      end
      nil
    end
  end
end

# A small HTTP client for the acceptance suite: one cookie jar per "browser", real CSRF
# tokens scraped from the pages the app renders, multipart uploads and JSON. Stdlib only,
# so the harness never depends on the framework under test.
require "net/http"
require "uri"
require "json"
require "securerandom"
require "time"

module Acceptance
  Response = Struct.new(:status, :headers, :body) do
    def [](name) = headers[name.downcase]
    def json = JSON.parse(body)
    def redirect? = (300..399).cover?(status)

    def location
      self["location"]&.then do |l|
        URI(l).request_uri
      rescue StandardError
        l
      end
    end
  end

  class Client
    attr_reader :base, :cookies

    def initialize(base)
      @base = URI(base)
      @cookies = {}
    end

    def get(path, headers: {}) = request(Net::HTTP::Get, path, headers:)
    def delete(path, headers: {}) = request(Net::HTTP::Delete, path, headers:)

    def post_form(path, fields, headers: {})
      request(Net::HTTP::Post, path, headers: { "Content-Type" => "application/x-www-form-urlencoded" }.merge(headers),
        body: URI.encode_www_form(fields))
    end

    def post_json(path, data, headers: {})
      body = data.is_a?(String) ? data : JSON.generate(data)
      request(Net::HTTP::Post, path, headers: { "Content-Type" => "application/json", "Accept" => "application/json" }.merge(headers), body:)
    end

    # fields: {name => String | [filename, content_type, bytes]}
    def post_multipart(path, fields, headers: {})
      boundary = "----acceptance#{SecureRandom.hex(8)}"
      body = +"".b
      fields.each do |name, value|
        body << "--#{boundary}\r\n".b
        if value.is_a?(Array)
          filename, type, bytes = value
          body << %(Content-Disposition: form-data; name="#{name}"; filename="#{filename}"\r\nContent-Type: #{type}\r\n\r\n).b
          body << bytes.b
        else
          body << %(Content-Disposition: form-data; name="#{name}"\r\n\r\n).b << value.to_s.b
        end
        body << "\r\n".b
      end
      body << "--#{boundary}--\r\n".b
      request(Net::HTTP::Post, path, headers: { "Content-Type" => "multipart/form-data; boundary=#{boundary}" }.merge(headers), body:)
    end

    # Follows one redirect chain with GETs (like a browser after a 302/303).
    def follow(resp, limit: 5)
      while resp.redirect? && limit.positive?
        resp = get(resp.location)
        limit -= 1
      end
      resp
    end

    # The CSRF token of the page: a hidden input whose name looks like a token, or the
    # csrf-token meta tag. Returns [field_name, token].
    def self.csrf(html)
      # The page-wide token (csrf-token meta) is valid for every form; a hidden field's
      # token may be bound to its own form's action (Rails per-form tokens).
      meta = html[/<meta[^>]*name=["']csrf-token["'][^>]*>/i]
      if meta
        field = html.scan(/<input\b[^>]*>/im).map { |t| t[/name=["']([^"']+)["']/i, 1] }.compact.find { |n| n =~ /csrf|authenticity|_token/i }
        field ||= html[/<meta[^>]*name=["']csrf-param["'][^>]*content=["']([^"']+)["']/i, 1] || "authenticity_token"
        return [field, unescape(meta[/content=["']([^"']*)["']/i, 1].to_s)]
      end
      html.scan(/<input\b[^>]*>/im).each do |tag|
        next unless /type=["']hidden["']/i.match?(tag)

        name = tag[/name=["']([^"']+)["']/i, 1]
        value = tag[/value=["']([^"']*)["']/i, 1]
        next unless name && value
        return [name, unescape(value)] if /csrf|authenticity|_token/i.match?(name)
      end
      nil
    end

    def self.unescape(s)
      s.gsub("&amp;", "&").gsub("&#43;", "+").gsub("&#x2B;", "+").gsub("&#61;", "=").gsub("&#x3D;", "=").gsub("&quot;", '"').gsub("&#47;", "/").gsub(
        "&#x2F;", "/"
      )
    end

    # GETs a page and returns its CSRF [name, token].
    def token_from(path)
      page = get(path)
      raise "GET #{path} → #{page.status}" unless page.status == 200

      self.class.csrf(page.body) or raise "no CSRF token on #{path}"
    end

    # The header-style token for JSON writes, taken from any page with a form or meta tag.
    def csrf_header(path = "/workshops")
      _, token = token_from(path)
      { "X-CSRF-Token" => token }
    end

    def sign_in(email, password = "password")
      name, token = token_from("/login")
      post_form("/login", { name => token, "email" => email, "password" => password })
    end

    def sign_out
      name, token = token_from("/workshops")
      post_form("/logout", { name => token })
    end

    def request(klass, path, headers: {}, body: nil)
      uri = URI.join(@base.to_s, path)
      req = klass.new(uri)
      headers.each { |k, v| req[k] = v }
      req["Cookie"] = @cookies.map { |k, v| "#{k}=#{v}" }.join("; ") unless @cookies.empty?
      req.body = body if body
      res = Net::HTTP.start(uri.host, uri.port, open_timeout: 5, read_timeout: 30) { |http| http.request(req) }
      Array(res.get_fields("set-cookie")).each { |c| store_cookie(c) }
      hdrs = res.each_header.to_h
      Response.new(res.code.to_i, hdrs, res.body.to_s.dup.force_encoding("UTF-8"))
    end

    private

    def store_cookie(line)
      pair, *attrs = line.split(";").map(&:strip)
      name, value = pair.split("=", 2)
      expired = attrs.any? do |a|
        a =~ /\Amax-age=0\z/i || (a =~ /\Aexpires=(.*)\z/i && begin
          Time.parse(::Regexp.last_match(1))
        rescue StandardError
          Time.now
        end < Time.now)
      end
      if expired || value.to_s.empty?
        @cookies.delete(name)
      else
        @cookies[name] = value
      end
    end
  end
end

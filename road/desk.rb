# Workshop Desk's data: the database, accounts, workshops, bookings and confirmation
# mail. Plain modules over Spinoff datasets, literal requires only, so the same file runs
# on CRuby and compiles natively with road-build.
require "spinoff"
require "json"
require "openssl"
require "securerandom"
require "road/password"
require_relative "db/migrations"

module Desk
  @db = nil
  @path = nil
  @observer = nil

  # An optional query observer (spin-profiler in a development boot). Every connection this
  # process opens gets it; nil, the default, keeps Spinoff's hooks detached.
  def self.observer = @observer

  def self.observer=(sink)
    @observer = sink
    @db.observer = sink if @db
  end

  def self.path = @path ||= ENV.fetch("DATABASE_PATH", "desk.sqlite3")

  # Points the app at another file before its first query (tests use a throwaway one).
  def self.path=(path)
    @db.close if @db
    @db = nil
    LiveReader.close
    @path = path
  end

  # One connection per process, opened on first use (after the server forks).
  def self.db
    if @db.nil?
      @db = Spinoff.sqlite(path, journal_mode: "wal", busy_timeout: 5000, foreign_keys: true)
      @db.observer = @observer unless @observer.nil?
    end
    @db
  end

  def self.migrate = Spinoff::Migrator.run(db, Spinoff.migrations)
  def self.latest_version = Spinoff.migrations.map { |m| m.version }.max

  def self.schema_version
    return 0 unless db.table_exists?("schema_info")
    db.single_value("SELECT version FROM schema_info", []) || 0
  end

  def self.storage_dir = ENV.fetch("STORAGE_DIR", "storage")
  def self.mail_dir = ENV.fetch("MAIL_SINK_DIR", "mail")
  def self.production? = ENV.fetch("APP_ENV", "development") == "production"
  def self.test_routes? = !production? || ENV["WORKSHOP_TEST_ROUTES"] == "1"
  def self.now = Time.now.utc
  def self.stamp(time = now) = Spinoff.timestamp(time)
  def self.iso(text) = Spinoff.time(text).strftime("%Y-%m-%dT%H:%M:%SZ")
  def self.form_time(text) = Spinoff.time(text).strftime("%Y-%m-%dT%H:%M")
  def self.human_time(text) = Spinoff.time(text).strftime("%Y-%m-%d %H:%M UTC")

  # "2026-12-20T10:00" (the form's format, UTC) → Time, or nil.
  def self.parse_form_time(text)
    m = text.to_s.strip.match(/\A(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d))?Z?\z/)
    return nil if m.nil?
    Time.utc(m[1].to_i, m[2].to_i, m[3].to_i, m[4].to_i, m[5].to_i, (m[6] || "0").to_i)
  rescue ArgumentError
    nil
  end

  # The host of an Origin header value ("http://example.test:4105" -> "example.test"),
  # comparable with Road's request host, which has no port either.
  def self.origin_host(origin)
    rest = origin.sub(%r{\A[a-zA-Z][a-zA-Z0-9+.-]*://}, "")
    rest.sub(%r{[:/].*\z}, "").downcase
  end

  def self.mkdir_p(dir)
    parts = dir.split("/")
    current = dir.start_with?("/") ? "" : "."
    parts.each do |part|
      next if part.empty?
      current = current + "/" + part
      Dir.mkdir(current) unless Dir.exist?(current)
    end
  end
end

# Road::Password (Road #4). Accounts made before it keep Desk's own format,
# "pbkdf2-sha256$120000$<32 hex salt>$<64 hex key>", until their next successful login,
# which stores a Road::Password digest instead (Users.authenticate).
module Passwords
  def self.digest(password) = Road::Password.digest(password)

  def self.verify(password, stored)
    return Road::Password.verify(password, stored) if Road::Password.parse(stored)
    legacy_verify(password, stored.to_s)
  end

  # True when stored should be replaced by digest(password) once it has verified.
  def self.upgrade?(stored) = Road::Password.needs_rehash?(stored)

  # Only Desk's former format, with its exact shape and cost; anything else is false.
  LEGACY_ITERATIONS = 120_000

  def self.legacy_verify(password, stored)
    parts = stored.split("$", -1)
    return false unless parts.length == 4 && parts[0] == "pbkdf2-sha256" && parts[1] == LEGACY_ITERATIONS.to_s
    return false unless parts[2].match?(/\A\h{32}\z/) && parts[3].match?(/\A\h{64}\z/)
    return false if password.empty? || password.bytesize > Road::Password::MAX_PASSWORD_BYTES
    key = OpenSSL::KDF.pbkdf2_hmac(password, salt: parts[2], iterations: LEGACY_ITERATIONS, length: 32, hash: "SHA256")
    Road.secure_compare(key.unpack1("H*"), parts[3])
  end
end

module Users
  def self.find(id) = Desk.db[:users].where(id: id).first

  def self.authenticate(email, password)
    user = Desk.db[:users].where(email: email.to_s.strip.downcase).first
    return nil if user.nil?
    stored = user["password_digest"].to_s
    return nil unless Passwords.verify(password.to_s, stored)
    if Passwords.upgrade?(stored)
      Desk.db[:users].where(id: user["id"]).update(password_digest: Passwords.digest(password.to_s))
    end
    user
  end
end

# The live seat count's own connection (LiveSeats reads through it, never through Desk.db).
# Under Puma each WebSocket runs on a thread of its own, beside the request thread. Reading
# through Desk.db there would share the connection a request may be writing on: a tick
# could send a booking that is then rolled back, and two threads would step one cache of
# statements. So each process has one read-only connection, opened on first use (after
# the server forks, and again in any forked child), used by one thread at a time, and
# each count is read in one snapshot. Natively every socket runs on the server's thread.
module LiveReader
  LOCK = Mutex.new if RUBY_ENGINE != "spinel"
  @db = nil
  @pid = 0
  @opened = 0

  # Seats left in workshop id as of the last commit, 0 for an unknown workshop.
  def self.remaining(id)
    if RUBY_ENGINE == "spinel"
      snapshot_remaining(id)
    else
      LOCK.synchronize { snapshot_remaining(id) }
    end
  end

  # Connections this process has opened: one, unless an error or a new path dropped it.
  def self.opened = @opened

  def self.close
    @db.close if @db && @pid == Process.pid
    @db = nil
  end

  def self.connection
    if @db.nil? || @pid != Process.pid
      @db = nil # a parent's connection is left alone in a forked child, never used
      @db = Spinoff.sqlite(Desk.path, readonly: true, busy_timeout: 5000)
      @db.observer = Desk.observer unless Desk.observer.nil?
      @pid = Process.pid
      @opened += 1
    end
    @db
  end

  # Both lookups in one read transaction, so they see the same committed state. On a
  # database error the connection is dropped and the next read opens a fresh one.
  def self.snapshot_remaining(id)
    db = connection
    db.run("BEGIN")
    begin
      workshop = Workshops.find(id, db)
      workshop ? Workshops.remaining(workshop, db) : 0
    ensure
      db.run("ROLLBACK")
    end
  rescue Spinoff::SQLiteError
    close
    raise
  end
end

# Puma's workers and a CRuby server.rb close their reader as they exit (a forked child's
# hook leaves its parent's connection alone). Natively the process exit releases it.
at_exit { LiveReader.close } if RUBY_ENGINE != "spinel"

module Workshops
  PER_PAGE = 10
  MAX_POSTER = 2 * 1024 * 1024
  MAX_FORM = 3 * 1024 * 1024 # the workshop forms' body: a poster plus fields (max_body:)

  # db is Desk.db unless a caller reads through its own connection (LiveSeats does).
  def self.find(id, db = Desk.db) = db[:workshops].where(id: id).first
  def self.booked(id, db = Desk.db) = db[:bookings].where(workshop_id: id).count
  def self.remaining(workshop, db = Desk.db) = workshop["capacity"] - booked(workshop["id"], db)

  def self.bookable?(workshop)
    workshop["canceled_at"].nil? && Spinoff.time(workshop["starts_at"]) > Desk.now
  end

  # One page of workshops, each with "remaining", newest start last.
  def self.page(q, page)
    sql = "SELECT w.*, w.capacity - (SELECT count(*) FROM bookings b WHERE b.workshop_id = w.id) AS remaining FROM workshops w"
    binds = []
    unless q.empty?
      sql += " WHERE instr(lower(w.title), lower(?)) > 0"
      binds << q
    end
    sql += " ORDER BY w.starts_at, w.id LIMIT ? OFFSET ?"
    binds << PER_PAGE + 1
    binds << (page - 1) * PER_PAGE
    Desk.db.fetch_all(sql, binds)
  end

  # Validates form fields; returns [attributes, errors]. booked is the confirmed count.
  def self.validate(fields, poster, booked)
    errors = []
    title = fields["title"].to_s.strip
    errors << "Title is required" if title.empty?
    errors << "Title is at most 120 characters" if title.length > 120
    starts = Desk.parse_form_time(fields["starts_at"])
    errors << "Start time must look like 2026-12-20T10:00 (UTC)" if starts.nil?
    capacity_text = fields["capacity"].to_s.strip
    capacity = capacity_text.match?(/\A\d{1,4}\z/) ? capacity_text.to_i : 0
    errors << "Capacity must be a whole number from 1 to 500" unless capacity >= 1 && capacity <= 500
    errors << "Capacity cannot be below the #{booked} seats already booked" if capacity >= 1 && capacity < booked
    ext = nil
    if poster && poster.size > 0
      if poster.size > MAX_POSTER
        errors << "Poster must be 2 MiB or smaller"
      else
        ext = poster_extension(poster.data)
        errors << "Poster must be a PNG or JPEG image" if ext.nil?
      end
    end
    attrs = {"title" => title, "starts_at" => starts ? Desk.stamp(starts) : "", "capacity" => capacity, "ext" => ext}
    [attrs, errors]
  end

  def self.poster_extension(bytes)
    head = bytes.b
    return "png" if head.start_with?("\x89PNG\r\n\x1A\n".b)
    return "jpg" if head.start_with?("\xFF\xD8\xFF".b)
    nil
  end

  def self.poster_dir = "#{Desk.storage_dir}/posters"

  def self.save_poster(poster, ext)
    Desk.mkdir_p(poster_dir)
    name = "#{SecureRandom.hex(12)}.#{ext}"
    poster.save_as("#{poster_dir}/#{name}")
    name
  end

  def self.create(attrs, poster)
    name = attrs["ext"] ? save_poster(poster, attrs["ext"]) : nil
    now = Desk.stamp
    Desk.db[:workshops].insert(title: attrs["title"], starts_at: attrs["starts_at"], capacity: attrs["capacity"],
                               poster: name, created_at: now, updated_at: now)
  end

  def self.update(id, attrs, poster)
    values = {title: attrs["title"], starts_at: attrs["starts_at"], capacity: attrs["capacity"], updated_at: Desk.stamp}
    values[:poster] = save_poster(poster, attrs["ext"]) if attrs["ext"]
    Desk.db[:workshops].where(id: id).update(values)
  end

  def self.cancel(id) = Desk.db[:workshops].where(id: id).update(canceled_at: Desk.stamp, updated_at: Desk.stamp)

  def self.api_json(workshop)
    {"id" => workshop["id"], "title" => workshop["title"], "starts_at" => Desk.iso(workshop["starts_at"]),
     "capacity" => workshop["capacity"], "remaining" => remaining(workshop), "room" => workshop["room"]}
  end
end

module Bookings
  # A booking the rules refuse: code is the API error, status the HTTP status.
  class Refused < StandardError
    attr_reader :code, :status

    def initialize(code, status)
      super(code)
      @code = code
      @status = status
    end
  end

  def self.find(id) = Desk.db[:bookings].where(id: id).first

  # Books a seat in one immediate transaction: the capacity check and the insert cannot
  # interleave with another process's, and the unique index backs the duplicate check.
  # The confirmation row commits with the booking (a transactional outbox).
  def self.book(workshop_id, user_id)
    Desk.db.transaction(immediate: true) do
      workshop = Workshops.find(workshop_id)
      raise Refused.new("not_found", 404) if workshop.nil?
      raise Refused.new("not_bookable", 422) unless Workshops.bookable?(workshop)
      raise Refused.new("already_booked", 409) if Desk.db[:bookings].where(workshop_id: workshop_id, user_id: user_id).any?
      raise Refused.new("sold_out", 409) if Workshops.booked(workshop_id) >= workshop["capacity"]
      now = Desk.stamp
      id = Desk.db[:bookings].insert(workshop_id: workshop_id, user_id: user_id, created_at: now)
      Desk.db[:confirmations].insert(booking_id: id, status: "pending", attempts: 0, created_at: now)
      id
    end
  rescue Spinoff::UniqueConstraintViolation
    raise Refused.new("already_booked", 409)
  end

  def self.cancel(id) = Desk.db[:bookings].where(id: id).delete

  def self.for_user(user_id)
    Desk.db.fetch_all("SELECT b.id, b.workshop_id, w.title, w.starts_at, w.canceled_at FROM bookings b " \
                     "JOIN workshops w ON w.id = b.workshop_id WHERE b.user_id = ? ORDER BY w.starts_at, b.id", [user_id])
  end

  def self.message(code)
    case code
    when "sold_out" then "Sorry, this workshop is full: no seats left."
    when "already_booked" then "You have already booked this workshop."
    when "not_bookable" then "This workshop can no longer be booked."
    else "This workshop was not found."
    end
  end
end

# Confirmation mail, delivered by the worker outside the request. Each file is named by
# its confirmation id and written with a rename, so a retry after a crash replaces the
# same file: the sink shows one mail per booking (at-least-once delivery, idempotent sink).
module Confirmations
  MAX_ATTEMPTS = 5

  def self.pending(limit)
    Desk.db.fetch_all("SELECT c.id, c.attempts, b.id AS booking_id, u.email, u.name, w.title, w.starts_at " \
                     "FROM confirmations c JOIN bookings b ON b.id = c.booking_id JOIN users u ON u.id = b.user_id " \
                     "JOIN workshops w ON w.id = b.workshop_id WHERE c.status = 'pending' ORDER BY c.id LIMIT ?", [limit])
  end

  # Delivers up to limit pending confirmations; returns how many were attempted.
  def self.deliver_pending(limit = 20)
    rows = pending(limit)
    rows.each do |row|
      attempts = row["attempts"] + 1
      begin
        if ENV["WORKSHOP_FAIL_MAIL_ONCE"] == "1" && row["attempts"] == 0
          raise IOError, "simulated transient mail failure"
        end
        write_mail(row)
        Desk.db[:confirmations].where(id: row["id"]).update(status: "sent", attempts: attempts, sent_at: Desk.stamp, last_error: nil)
        puts "worker: sent confirmation #{row["id"]} for booking #{row["booking_id"]}"
      rescue StandardError => e
        status = attempts >= MAX_ATTEMPTS ? "failed" : "pending"
        Desk.db[:confirmations].where(id: row["id"]).update(status: status, attempts: attempts, last_error: e.message)
        puts "worker: confirmation #{row["id"]} attempt #{attempts} failed (#{e.message}); #{status}"
      end
    end
    rows.length
  end

  def self.write_mail(row)
    dir = Desk.mail_dir
    Desk.mkdir_p(dir)
    final = "#{dir}/confirmation-#{row["id"]}.eml"
    temp = "#{final}.tmp"
    File.write(temp, render(row))
    File.rename(temp, final)
  end

  def self.render(row)
    when_text = Desk.human_time(row["starts_at"])
    boundary = "desk-#{row["id"]}"
    text = "Hello #{row["name"]},\n\nYou have a seat at #{row["title"]} on #{when_text}.\n" \
           "Booking #{row["booking_id"]}. Cancel any time from My Bookings.\n"
    html = "<p>Hello #{Road.h(row["name"])},</p><p>You have a seat at <strong>#{Road.h(row["title"])}</strong> " \
           "on #{Road.h(when_text)}.</p><p>Booking #{row["booking_id"]}.</p>"
    [
      "From: Workshop Desk <desk@example.test>",
      "To: #{row["name"]} <#{row["email"]}>",
      "Subject: Booking confirmed: #{row["title"]}",
      "X-Booking-Id: #{row["booking_id"]}",
      "MIME-Version: 1.0",
      "Content-Type: multipart/alternative; boundary=\"#{boundary}\"",
      "",
      "--#{boundary}",
      "Content-Type: text/plain; charset=UTF-8",
      "Content-Transfer-Encoding: 8bit",
      "",
      text,
      "--#{boundary}",
      "Content-Type: text/html; charset=UTF-8",
      "Content-Transfer-Encoding: 8bit",
      "",
      html,
      "--#{boundary}--",
      ""
    ].join("\r\n")
  end
end

# Demo data only: recreates the database from contract/seed.json.
module Seed
  def self.offset_time(spec)
    m = spec.match(/\A([+-])(\d+)d\z/)
    raise ArgumentError, "bad seed offset #{spec}" if m.nil?
    today = Desk.now
    base = Time.utc(today.year, today.month, today.day, 10, 0, 0)
    days = m[2].to_i * 86_400
    m[1] == "+" ? base + days : base - days
  end

  def self.load(path)
    data = JSON.parse(File.read(path)) # UTF-8 under any locale: app.rb sets it (Road #11)
    digest = Passwords.digest(data["password"])
    now = Desk.stamp
    db = Desk.db
    db.transaction do
      data["users"].each do |u|
        db[:users].insert(id: u["id"], email: u["email"], name: u["name"], role: u["role"], password_digest: digest)
      end
      data["workshops"].each do |w|
        db[:workshops].insert(id: w["id"], title: w["title"], starts_at: Desk.stamp(offset_time(w["starts_at"])),
                              capacity: w["capacity"], created_at: now, updated_at: now)
      end
      data["bookings"].each do |b|
        db[:bookings].insert(id: b["id"], workshop_id: b["workshop_id"], user_id: b["user_id"], created_at: now)
        db[:confirmations].insert(booking_id: b["id"], status: "sent", attempts: 1, sent_at: now, created_at: now)
      end
    end
  end
end

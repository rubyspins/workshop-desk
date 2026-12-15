# Workshop Desk's data layer on Sequel datasets: accounts, workshops, bookings and the
# confirmation outbox. No models: Roda leaves persistence to the app, and datasets are
# Sequel's plainest layer.
require "bcrypt"
require "json"
require "securerandom"
require "fileutils"
require "erb"
require_relative "../db"

module Desk
  def self.storage_dir = ENV.fetch("STORAGE_DIR", "storage")
  def self.mail_dir = ENV.fetch("MAIL_SINK_DIR", "mail")
  def self.production? = ENV.fetch("APP_ENV", "development") == "production"
  def self.test_routes? = !production? || ENV["WORKSHOP_TEST_ROUTES"] == "1"
  def self.now = Time.now.utc
  def self.iso(time) = time.utc.strftime("%Y-%m-%dT%H:%M:%SZ")
  def self.human(time) = time.utc.strftime("%Y-%m-%d %H:%M UTC")

  def self.migrate(target = nil)
    Sequel::Migrator.run(DB, File.expand_path("../migrate", __dir__), target: target)
  end

  def self.schema_current? = Sequel::Migrator.is_current?(DB, File.expand_path("../migrate", __dir__))

  # "2026-12-20T10:00" (UTC) → Time, or nil.
  def self.parse_form_time(text)
    m = text.to_s.strip.match(/\A(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d))?Z?\z/)
    m && Time.utc(*m.captures.first(5).map(&:to_i), m[6].to_i)
  rescue ArgumentError
    nil
  end
end

module Users
  def self.find(id) = DB[:users].first(id: id)

  def self.authenticate(email, password)
    user = DB[:users].first(email: email.to_s.strip.downcase)
    user if user && BCrypt::Password.new(user[:password_digest]) == password.to_s
  end
end

module Workshops
  PER_PAGE = 10
  MAX_POSTER = 2 * 1024 * 1024

  def self.find(id) = DB[:workshops].first(id: id)
  def self.booked(id) = DB[:bookings].where(workshop_id: id).count
  def self.remaining(workshop) = workshop[:capacity] - booked(workshop[:id])
  def self.bookable?(w) = w[:canceled_at].nil? && w[:starts_at] > Desk.now

  def self.with_remaining
    booked = DB[:bookings].where(workshop_id: Sequel[:workshops][:id]).select { count.function.* }
    DB[:workshops].select_all(:workshops).select_append((Sequel[:capacity] - booked).as(:remaining))
  end

  def self.page(q, number)
    ds = with_remaining.order(:starts_at, :id)
    ds = ds.where(Sequel.ilike(:title, "%#{DB.dataset.escape_like(q)}%")) unless q.empty?
    ds.paginate(number, PER_PAGE)
  end

  def self.validate(params, poster, booked)
    errors = []
    title = params["title"].to_s.strip
    errors << "Title is required" if title.empty?
    errors << "Title is at most 120 characters" if title.length > 120
    starts = Desk.parse_form_time(params["starts_at"])
    errors << "Start time must look like 2026-12-20T10:00 (UTC)" unless starts
    capacity = Integer(params["capacity"].to_s, exception: false)
    errors << "Capacity must be a whole number from 1 to 500" unless capacity&.between?(1, 500)
    errors << "Capacity cannot be below the #{booked} seats already booked" if capacity && capacity >= 1 && capacity < booked
    ext = nil
    if poster
      if poster[:tempfile].size > MAX_POSTER
        errors << "Poster must be 2 MiB or smaller"
      else
        ext = poster_extension(poster[:tempfile].read(8).to_s)
        poster[:tempfile].rewind
        errors << "Poster must be a PNG or JPEG image" unless ext
      end
    end
    [{title: title, starts_at: starts, capacity: capacity, ext: ext}, errors]
  end

  def self.poster_extension(head)
    return "png" if head.b.start_with?("\x89PNG\r\n\x1A\n".b)
    return "jpg" if head.b.start_with?("\xFF\xD8\xFF".b)
    nil
  end

  def self.poster_dir = File.join(Desk.storage_dir, "posters")

  def self.save_poster(poster, ext)
    FileUtils.mkdir_p(poster_dir)
    name = "#{SecureRandom.hex(12)}.#{ext}"
    FileUtils.cp(poster[:tempfile].path, File.join(poster_dir, name))
    name
  end

  def self.create(attrs, poster)
    now = Desk.now
    DB[:workshops].insert(title: attrs[:title], starts_at: attrs[:starts_at], capacity: attrs[:capacity],
                          poster: attrs[:ext] && save_poster(poster, attrs[:ext]), created_at: now, updated_at: now)
  end

  def self.update(id, attrs, poster)
    values = {title: attrs[:title], starts_at: attrs[:starts_at], capacity: attrs[:capacity], updated_at: Desk.now}
    values[:poster] = save_poster(poster, attrs[:ext]) if attrs[:ext]
    DB[:workshops].where(id: id).update(values)
  end

  def self.cancel(id) = DB[:workshops].where(id: id).update(canceled_at: Desk.now, updated_at: Desk.now)

  def self.api_json(w)
    {id: w[:id], title: w[:title], starts_at: Desk.iso(w[:starts_at]), capacity: w[:capacity], remaining: remaining(w), room: w[:room]}
  end
end

module Bookings
  class Refused < StandardError
    attr_reader :code, :status

    def initialize(code, status)
      super(code)
      @code = code
      @status = status
    end
  end

  MESSAGES = {
    "sold_out" => "Sorry, this workshop is full: no seats left.",
    "already_booked" => "You have already booked this workshop.",
    "not_bookable" => "This workshop can no longer be booked.",
    "not_found" => "This workshop was not found."
  }.freeze

  def self.find(id) = DB[:bookings].first(id: id)

  # BEGIN IMMEDIATE takes SQLite's write lock before the capacity check, so two processes
  # cannot both see the last seat free. The unique index backs the duplicate check, and
  # the confirmation row commits with the booking.
  def self.book(workshop_id, user_id)
    DB.transaction(mode: :immediate) do
      workshop = Workshops.find(workshop_id) or raise Refused.new("not_found", 404)
      raise Refused.new("not_bookable", 422) unless Workshops.bookable?(workshop)
      raise Refused.new("already_booked", 409) if DB[:bookings].where(workshop_id: workshop_id, user_id: user_id).any?
      raise Refused.new("sold_out", 409) if Workshops.booked(workshop_id) >= workshop[:capacity]
      now = Desk.now
      id = DB[:bookings].insert(workshop_id: workshop_id, user_id: user_id, created_at: now)
      DB[:confirmations].insert(booking_id: id, status: "pending", attempts: 0, created_at: now)
      id
    end
  rescue Sequel::UniqueConstraintViolation
    raise Refused.new("already_booked", 409)
  end

  def self.cancel(id) = DB[:bookings].where(id: id).delete

  def self.for_user(user_id)
    DB[:bookings].join(:workshops, id: :workshop_id).where(user_id: user_id)
      .select(Sequel[:bookings][:id], :workshop_id, :title, :starts_at, :canceled_at)
      .order(:starts_at, Sequel[:bookings][:id]).all
  end
end

# Delivered by bin/worker (rake worker) outside the request. One file per confirmation
# id, written with a rename: a retry replaces the same file, so the sink shows one mail per
# booking (at-least-once delivery into an idempotent sink).
module Confirmations
  MAX_ATTEMPTS = 5

  def self.pending(limit)
    DB[:confirmations].join(:bookings, id: :booking_id).join(:users, id: :user_id).join(:workshops, id: Sequel[:bookings][:workshop_id])
      .where(status: "pending").order(Sequel[:confirmations][:id]).limit(limit)
      .select(Sequel[:confirmations][:id], :attempts, Sequel[:bookings][:id].as(:booking_id), :email, :name, :title, :starts_at).all
  end

  def self.deliver_pending(limit = 20)
    rows = pending(limit)
    rows.each do |row|
      attempts = row[:attempts] + 1
      begin
        raise IOError, "simulated transient mail failure" if ENV["WORKSHOP_FAIL_MAIL_ONCE"] == "1" && row[:attempts].zero?
        write_mail(row)
        DB[:confirmations].where(id: row[:id]).update(status: "sent", attempts: attempts, sent_at: Desk.now, last_error: nil)
        puts "worker: sent confirmation #{row[:id]} for booking #{row[:booking_id]}"
      rescue StandardError => e
        status = attempts >= MAX_ATTEMPTS ? "failed" : "pending"
        DB[:confirmations].where(id: row[:id]).update(status: status, attempts: attempts, last_error: e.message)
        puts "worker: confirmation #{row[:id]} attempt #{attempts} failed (#{e.message}); #{status}"
      end
    end
    rows.size
  end

  def self.write_mail(row)
    FileUtils.mkdir_p(Desk.mail_dir)
    final = File.join(Desk.mail_dir, "confirmation-#{row[:id]}.eml")
    File.write("#{final}.tmp", render(row))
    File.rename("#{final}.tmp", final)
  end

  def self.render(row)
    boundary = "desk-#{row[:id]}"
    h = ->(s) { ERB::Util.html_escape(s.to_s) }
    text = "Hello #{row[:name]},\n\nYou have a seat at #{row[:title]} on #{Desk.human(row[:starts_at])}.\n" \
           "Booking #{row[:booking_id]}. Cancel any time from My Bookings.\n"
    html = "<p>Hello #{h.(row[:name])},</p><p>You have a seat at <strong>#{h.(row[:title])}</strong> " \
           "on #{Desk.human(row[:starts_at])}.</p><p>Booking #{row[:booking_id]}.</p>"
    <<~MAIL.gsub("\n", "\r\n")
      From: Workshop Desk <desk@example.test>
      To: #{row[:name]} <#{row[:email]}>
      Subject: Booking confirmed: #{row[:title]}
      X-Booking-Id: #{row[:booking_id]}
      MIME-Version: 1.0
      Content-Type: multipart/alternative; boundary="#{boundary}"

      --#{boundary}
      Content-Type: text/plain; charset=UTF-8
      Content-Transfer-Encoding: 8bit

      #{text}
      --#{boundary}
      Content-Type: text/html; charset=UTF-8
      Content-Transfer-Encoding: 8bit

      #{html}
      --#{boundary}--
    MAIL
  end
end

module Seed
  def self.offset_time(spec)
    sign, days = spec.match(/\A([+-])(\d+)d\z/).captures
    t = Desk.now
    Time.utc(t.year, t.month, t.day, 10) + (sign == "+" ? 1 : -1) * days.to_i * 86_400
  end

  def self.load(path)
    data = JSON.parse(File.read(path, encoding: "UTF-8"))
    digest = BCrypt::Password.create(data["password"])
    now = Desk.now
    DB.transaction do
      data["users"].each { |u| DB[:users].insert(id: u["id"], email: u["email"], name: u["name"], role: u["role"], password_digest: digest) }
      data["workshops"].each do |w|
        DB[:workshops].insert(id: w["id"], title: w["title"], starts_at: offset_time(w["starts_at"]), capacity: w["capacity"],
                              created_at: now, updated_at: now)
      end
      data["bookings"].each do |b|
        DB[:bookings].insert(id: b["id"], workshop_id: b["workshop_id"], user_id: b["user_id"], created_at: now)
        DB[:confirmations].insert(booking_id: b["id"], status: "sent", attempts: 1, sent_at: now, created_at: now)
      end
    end
  end
end

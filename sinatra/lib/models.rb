# Sequel::Model classes for Workshop Desk.
require "bcrypt"
require "securerandom"
require "fileutils"
require_relative "db"

module Desk
  def self.storage_dir = ENV.fetch("STORAGE_DIR", "storage")
  def self.mail_dir = ENV.fetch("MAIL_SINK_DIR", "mail")
  def self.production? = ENV.fetch("APP_ENV", "development") == "production"
  def self.human(time) = time.utc.strftime("%Y-%m-%d %H:%M UTC")

  def self.parse_time(text)
    m = text.to_s.strip.match(/\A(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d))?Z?\z/)
    m && Time.utc(*m.captures.first(5).map(&:to_i), m[6].to_i)
  rescue ArgumentError
    nil
  end
end

class User < Sequel::Model
  one_to_many :bookings

  def self.authenticate(email, password)
    user = first(email: email.to_s.strip.downcase)
    user if user && BCrypt::Password.new(user.password_digest) == password.to_s
  end

  def password=(plain)
    self.password_digest = BCrypt::Password.create(plain)
  end

  def organizer? = role == "organizer"
  def member? = role == "member"
end

class Workshop < Sequel::Model
  PER_PAGE = 10
  MAX_POSTER = 2 * 1024 * 1024

  one_to_many :bookings
  attr_accessor :upload # {tempfile:, …} from Rack's multipart parser

  dataset_module do
    def search(q) = q.to_s.empty? ? self : where(Sequel.ilike(:title, "%#{escape_like(q)}%"))

    def with_remaining
      booked = DB[:bookings].where(workshop_id: Sequel[:workshops][:id]).select { count.function.* }
      select_all(:workshops).select_append((Sequel[:capacity] - booked).as(:remaining_seats))
    end
  end

  def remaining = capacity - bookings_dataset.count
  def canceled? = !canceled_at.nil?
  def bookable? = !canceled? && starts_at > Time.now.utc
  def poster_path = poster && File.join(Desk.storage_dir, "posters", poster)

  # Assigns form fields; strings are parsed here so validation can report them.
  def assign(params)
    self.title = params["title"].to_s.strip
    self.starts_at = Desk.parse_time(params["starts_at"])
    self.capacity = Integer(params["capacity"].to_s, exception: false)
    self.upload = params["poster"].is_a?(Hash) ? params["poster"] : nil
    self
  end

  def validate
    super
    validates_presence :title, message: "is required"
    validates_max_length 120, :title, message: "is at most 120 characters"
    errors.add(:starts_at, "must look like 2026-12-20T10:00 (UTC)") unless starts_at
    validates_integer :capacity, message: "must be a whole number from 1 to 500"
    errors.add(:capacity, "must be a whole number from 1 to 500") if capacity && !capacity.between?(1, 500)
    if !new? && capacity && capacity < (booked = bookings_dataset.count)
      errors.add(:capacity, "cannot be below the #{booked} seats already booked")
    end
    validate_upload if upload
  end

  def before_save
    if upload && errors.empty?
      FileUtils.mkdir_p(File.join(Desk.storage_dir, "posters"))
      self.poster = "#{SecureRandom.hex(12)}.#{@upload_ext}"
      FileUtils.cp(upload[:tempfile].path, poster_path)
    end
    super
  end

  private

  def validate_upload
    file = upload[:tempfile]
    return errors.add(:poster, "must be 2 MiB or smaller") if file.size > MAX_POSTER

    head = File.binread(file.path, 8).to_s.b
    @upload_ext = if head.start_with?("\x89PNG\r\n\x1A\n".b) then "png"
                  elsif head.start_with?("\xFF\xD8\xFF".b) then "jpg"
                  end
    errors.add(:poster, "must be a PNG or JPEG image") unless @upload_ext
  end
end

class Booking < Sequel::Model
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
    "not_bookable" => "This workshop can no longer be booked."
  }.freeze

  many_to_one :workshop
  many_to_one :user
  one_to_one :confirmation

  # BEGIN IMMEDIATE: the capacity check and the insert hold SQLite's write lock together.
  # The confirmation row commits with the booking (outbox).
  def self.book!(workshop_id, user)
    db.transaction(mode: :immediate) do
      workshop = Workshop[workshop_id] or raise Refused.new("not_found", 404)
      raise Refused.new("not_bookable", 422) unless workshop.bookable?
      raise Refused.new("already_booked", 409) if where(workshop_id: workshop.id, user_id: user.id).any?
      raise Refused.new("sold_out", 409) if workshop.bookings_dataset.count >= workshop.capacity

      booking = create(workshop_id: workshop.id, user_id: user.id)
      Confirmation.create(booking_id: booking.id)
      booking
    end
  rescue Sequel::UniqueConstraintViolation
    raise Refused.new("already_booked", 409)
  end
end

class Confirmation < Sequel::Model
  MAX_ATTEMPTS = 5
  many_to_one :booking
end

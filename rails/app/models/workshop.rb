class Workshop < ApplicationRecord
  MAX_POSTER = 2.megabytes
  PER_PAGE = 10

  has_many :bookings, dependent: :destroy
  has_one_attached :poster

  after_update_commit -> { SeatsChannel.changed(self) }, if: -> { saved_change_to_capacity? }

  validates :title, presence: true, length: {maximum: 120}
  validates :starts_at, presence: {message: "must look like 2026-12-20T10:00 (UTC)"}
  validates :capacity, numericality: {only_integer: true, in: 1..500}
  validate :capacity_covers_bookings, :poster_is_a_small_image

  scope :search, ->(q) { q.present? ? where("title LIKE ?", "%#{sanitize_sql_like(q)}%") : all }
  scope :with_remaining, -> {
    select("workshops.*, workshops.capacity - (SELECT count(*) FROM bookings WHERE bookings.workshop_id = workshops.id) AS remaining_seats")
  }

  def remaining = capacity - bookings.count
  def canceled? = canceled_at.present?
  def bookable? = !canceled? && starts_at.future?
  def cancel! = update!(canceled_at: Time.current)

  private

  def capacity_covers_bookings
    return unless persisted? && capacity.is_a?(Integer)
    booked = bookings.count
    errors.add(:capacity, "cannot be below the #{booked} seats already booked") if capacity < booked
  end

  # Active Storage trusts the filename when the bytes carry no signature, so check the
  # magic bytes ourselves.
  def poster_is_a_small_image
    return unless attachment_changes["poster"]
    blob = attachment_changes["poster"].blob
    if blob.byte_size > MAX_POSTER
      errors.add(:poster, "must be 2 MiB or smaller")
    else
      io = attachment_changes["poster"].attachable
      io = io.respond_to?(:tempfile) ? io.tempfile : io
      head = io.respond_to?(:path) ? File.binread(io.path, 8).to_s : ""
      errors.add(:poster, "must be a PNG or JPEG image") unless head.start_with?("\x89PNG\r\n\x1A\n".b, "\xFF\xD8\xFF".b)
    end
  end
end

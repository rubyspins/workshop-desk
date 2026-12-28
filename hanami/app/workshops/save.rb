# frozen_string_literal: true

require "fileutils"
require "securerandom"

module Desk
  module Workshops
    # Validates the organizer's form input, stores an uploaded poster and creates or updates the
    # workshop. Success(workshop) or Failure([:invalid, errors, input]).
    class Save < Desk::Operation
      include Deps["repos.workshop_repo", "repos.booking_repo", "settings"]

      MAX_POSTER = 2 * 1024 * 1024
      SIGNATURES = { "png" => "\x89PNG\r\n\x1A\n".b, "jpg" => "\xFF\xD8\xFF".b }.freeze

      def call(input, id: nil)
        attributes = step validate(input, id)
        attributes[:poster] = step store_poster(input[:poster]) if input[:poster]
        id ? workshop_repo.update(id, attributes) : workshop_repo.create(attributes)
      end

      private

      def validate(input, id)
        errors = []
        title = input[:title].to_s.strip
        errors << "Title is required" if title.empty?
        errors << "Title is at most 120 characters" if title.length > 120
        starts_at = parse_time(input[:starts_at])
        errors << "Starts at must look like 2026-12-20T10:00 (UTC)" unless starts_at
        capacity = Integer(input[:capacity].to_s, exception: false)
        if capacity.nil? || !capacity.between?(1, 500)
          errors << "Capacity must be a whole number from 1 to 500"
        elsif id && capacity < (booked = booking_repo.count_for(id))
          errors << "Capacity cannot be below the #{booked} seats already booked"
        end
        errors.concat(poster_errors(input[:poster])) if input[:poster]
        return Failure[:invalid, errors] if errors.any?

        Success({ title:, starts_at:, capacity: })
      end

      def poster_errors(upload)
        file = upload[:tempfile]
        return ["Poster must be 2 MiB or smaller"] if file.size > MAX_POSTER
        return ["Poster must be a PNG or JPEG image"] unless extension(file)

        []
      end

      def store_poster(upload)
        dir = File.join(settings.storage_dir, "posters")
        FileUtils.mkdir_p(dir)
        name = "#{SecureRandom.hex(12)}.#{extension(upload[:tempfile])}"
        FileUtils.cp(upload[:tempfile].path, File.join(dir, name))
        Success(name)
      end

      def extension(file)
        head = File.binread(file.path, 8).to_s.b
        SIGNATURES.find { |_, magic| head.start_with?(magic) }&.first
      end

      def parse_time(text)
        m = text.to_s.strip.match(/\A(\d{4})-(\d\d)-(\d\d)[T ](\d\d):(\d\d)(?::(\d\d))?Z?\z/)
        m && Time.utc(*m.captures.first(5).map(&:to_i), m[6].to_i)
      rescue ArgumentError
        nil
      end
    end
  end
end

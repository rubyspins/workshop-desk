# Live seat counts (contract: "Live seats", Rails variant). Anyone may subscribe: seat
# counts are public. The current count is sent on subscribe; Workshop and Booking
# broadcast after each commit that changes it. In production the broadcast goes through
# Solid Cable, a table every web process polls, so a booking made by any process reaches
# every subscriber.
class SeatsChannel < ApplicationCable::Channel
  def subscribed
    workshop = Workshop.find_by(id: params[:workshop_id])
    return reject unless workshop
    stream_for workshop
    transmit SeatsChannel.payload(workshop)
  end

  def self.payload(workshop) = {workshop_id: workshop.id, remaining: workshop.remaining}

  def self.changed(workshop) = broadcast_to(workshop, payload(workshop))
end

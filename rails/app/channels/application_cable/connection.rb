module ApplicationCable
  # Signed-out visitors may connect: the only channel, SeatsChannel, serves public seat
  # counts. current_user is nil for them. ActionCable's own Origin check (same host as
  # the request) still refuses cross-site connections.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = Session.find_by(id: cookies.signed[:session_id])&.user
    end
  end
end

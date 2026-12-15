# frozen_string_literal: true

module Desk
  module Structs
    class User < Desk::DB::Struct
      def organizer? = role == "organizer"
      def member? = role == "member"
    end
  end
end

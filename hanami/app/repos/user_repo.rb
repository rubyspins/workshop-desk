# frozen_string_literal: true

require "bcrypt"

module Desk
  module Repos
    class UserRepo < Desk::DB::Repo
      def find(id) = users.by_pk(id).one

      def authenticate(email, password)
        user = users.where(email: email.to_s.strip.downcase).one
        user if user && BCrypt::Password.new(user.password_digest) == password.to_s
      end
    end
  end
end

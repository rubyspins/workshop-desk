# CRuby: bundle exec ruby server.rb migrate, then
#   bundle exec puma -t 1:1 -w 2 -b tcp://127.0.0.1:4105 config.ru
require_relative "app"
run DeskApp

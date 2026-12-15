# frozen_string_literal: true

desc "Deliver booking confirmations until TERM/INT"
task worker: :environment do
  $stdout.sync = true
  deliver = Hanami.app["confirmations.deliver"]
  stop = false
  %w[TERM INT].each { |signal| trap(signal) { stop = true } }
  puts "hanami worker: delivering to #{Hanami.app["settings"].mail_sink_dir}"
  until stop
    handled = deliver.call.value!
    sleep 0.5 if handled.zero?
  end
  puts "hanami worker: stopped"
end

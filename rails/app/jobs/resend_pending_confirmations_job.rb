# The safety net for the gap between the booking commit and the enqueue (the queue is a
# separate SQLite file): any confirmation still pending after a minute is enqueued again.
class ResendPendingConfirmationsJob < ApplicationJob
  queue_as :default

  def perform
    Confirmation.pending.where(created_at: ...1.minute.ago).find_each do |confirmation|
      DeliverConfirmationJob.perform_later(confirmation)
    end
  end
end

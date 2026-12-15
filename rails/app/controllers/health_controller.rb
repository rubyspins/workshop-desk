class HealthController < ActionController::Base
  def up = render(json: {status: "ok"})

  def ready
    if ActiveRecord::Base.connection_pool.migration_context.needs_migration?
      render json: {status: "migrations pending"}, status: :service_unavailable
    else
      render json: {status: "ready"}
    end
  end

  def boom = raise("boom: a deliberate unhandled error")
end

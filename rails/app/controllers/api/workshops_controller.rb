module Api
  class WorkshopsController < BaseController
    def show
      workshop = Workshop.find(params.expect(:id))
      data = workshop.as_json(only: %i[id title capacity room]).merge(
        "starts_at" => workshop.starts_at.utc.iso8601, "remaining" => workshop.remaining)
      data = data.slice("id", "title", "starts_at", "capacity", "remaining", "room")
      response.headers["Cache-Control"] = "private, max-age=0"
      render json: data if stale?(etag: ["workshop", workshop.id, workshop.updated_at, data["remaining"], "v1"])
    end
  end
end

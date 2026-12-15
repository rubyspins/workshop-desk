class WorkshopsController < ApplicationController
  allow_unauthenticated_access only: %i[ index show poster ]
  before_action :resume_session, only: %i[ index show ]
  before_action :require_organizer, except: %i[ index show poster ]
  before_action :set_workshop, only: %i[ show edit update cancel poster ]

  def index
    @q = params[:q].to_s.strip
    @page = [params[:page].to_i, 1].max
    rows = Workshop.with_remaining.search(@q).order(:starts_at, :id)
      .offset((@page - 1) * Workshop::PER_PAGE).limit(Workshop::PER_PAGE + 1).to_a
    @more = rows.size > Workshop::PER_PAGE
    @workshops = rows.first(Workshop::PER_PAGE)
  end

  def show
  end

  def poster
    return head :not_found unless @workshop.poster.attached?
    expires_in 1.hour, public: true
    send_data @workshop.poster.download, type: @workshop.poster.content_type, disposition: "inline"
  end

  def new
    @workshop = Workshop.new(capacity: 10)
  end

  def create
    @workshop = Workshop.new(workshop_params)
    if @workshop.save
      redirect_to @workshop, status: :see_other
    else
      render :new, status: :unprocessable_entity
    end
  end

  def edit
  end

  def update
    if @workshop.update(workshop_params)
      redirect_to @workshop, status: :see_other
    else
      render :edit, status: :unprocessable_entity
    end
  end

  def cancel
    @workshop.cancel!
    redirect_to @workshop, status: :see_other
  end

  private

  def set_workshop
    @workshop = Workshop.find(params.expect(:id))
  end

  # The shared contract posts flat field names (title, starts_at, …), not workshop[title].
  def workshop_params
    params.permit(:title, :starts_at, :capacity, :poster).compact_blank
  end
end

class ChecksController < ApplicationController
  before_action :set_check, only: %i[show edit update destroy]

  def index
    @checks = Check.in_overview_order(Check.all.to_a)
    @summaries = DailySummary.for_bars(@checks)
  end

  def show
    @summaries = DailySummary.for_bars([ @check ])
    @down_periods = @check.down_periods.where(started_at: Check::HISTORY.ago..)
      .or(@check.down_periods.ongoing).recent_first
    @results = @check.results.recent_first.limit(50)
  end

  def new
    @check = Check.new(kind: params[:kind].presence_in(Check::KINDS) || "website",
      interval_minutes: Check::DEFAULT_INTERVAL, failure_threshold: Check::DEFAULT_FAILURE_THRESHOLD)
  end

  def create
    @check = Check.new(kind: params.dig(:check, :kind).presence_in(Check::KINDS) || "website")
    @check.assign_attributes(check_params)

    if @check.save
      notice = @check.heartbeat? ? "#{@check.name} is ready. Point its server at the ping URL below." : "Flatline is now watching #{@check.name}."
      redirect_to @check, notice:
    else
      render :new, status: :unprocessable_content
    end
  end

  def edit
  end

  def update
    if @check.update(check_params)
      @check.reschedule_after_edit
      redirect_to @check, notice: "Changes saved."
    else
      render :edit, status: :unprocessable_content
    end
  end

  def destroy
    @check.destroy!
    redirect_to root_path, notice: "#{@check.name} was removed.", status: :see_other
  end

  private
    def set_check
      @check = Check.find(params[:id])
    end

    # The kind is set when a check is added and never changes.
    def check_params
      if @check.heartbeat?
        params.expect(check: %i[name group_name interval_minutes grace_minutes])
      else
        params.expect(check: %i[name url group_name interval_minutes required_phrase expected_status failure_threshold])
      end
    end
end

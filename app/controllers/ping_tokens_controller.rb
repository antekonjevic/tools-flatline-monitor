# Replacing a heartbeat's secret ping token. The old ping URLs stop working.
class PingTokensController < ApplicationController
  def update
    check = Check.heartbeats.find(params[:check_id])
    check.regenerate_ping_token!
    redirect_to check, notice: "#{check.name} has new ping URLs. The old ones no longer work, so update the server that pings it."
  end
end

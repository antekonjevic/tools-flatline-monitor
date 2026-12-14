# Where alerts go, recent alerts with any that couldn't be sent, and a test.
class AlertsController < ApplicationController
  def show
    @channels = Alert::CHANNELS.index_with { |channel| Alert.sender_for(channel) }
    @alerts = Alert.recent_first.includes(:check).limit(50)
  end

  def create
    if Alert.configured_channels.empty?
      redirect_to alerts_path, alert: "No alert channel is set up yet. Add one to flatline.env first."
    else
      Alert.send_test
      redirect_to alerts_path, notice: "A test alert is on its way to #{Alert.configured_channels.to_sentence}."
    end
  end
end

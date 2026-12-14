# Sends one alert to one channel. A failure is retried a few times over
# about five minutes; after that the alert shows as failed in the admin area.
# Each channel has its own job, so one that fails doesn't stop the others.
class DeliverAlertJob < ApplicationJob
  ATTEMPTS = 5

  # Queued from inside the transaction that records a check's result.
  self.enqueue_after_transaction_commit = true

  retry_on StandardError, attempts: ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.failed!(error)
  end

  # The alert was pruned after the job was queued.
  discard_on ActiveJob::DeserializationError

  def perform(alert)
    return if alert.sent?

    alert.increment!(:attempts)
    Alert.sender_for(alert.channel).deliver(alert)
    alert.update!(status: "sent", sent_at: Time.current, error: nil)
  rescue StandardError => error
    alert.update_columns(error: Alert.describe(error), updated_at: Time.current) if alert.persisted?
    raise
  end
end

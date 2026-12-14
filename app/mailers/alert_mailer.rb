class AlertMailer < ActionMailer::Base
  def alert(alert)
    body = [ alert.body, alert.url ].compact_blank.join("\n\n")

    mail(to: Flatline::Alerts.to, from: Flatline::Alerts.from, subject: alert.title,
      delivery_method_options: Flatline::Alerts.smtp.to_h) do |format|
      format.text { render plain: body }
    end
  end
end

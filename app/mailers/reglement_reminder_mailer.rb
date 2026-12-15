# frozen_string_literal: true

require_relative "liquid_drops/application_drop"
require_relative "liquid_drops/activity_drop"

class ReglementReminderMailer < ApplicationMailer
  prepend_view_path NotificationTemplate.resolver

  def send_reglement_reminder(user, reglements)
    name = School.first.name
    @user = user

    @reglements = reglements.as_json
    @reglements.each do |reglement|
      payment_status = PaymentStatus.find(reglement["payment_status_id"]).as_json
      reglement["status"] =
        "<a type='button' style='color: white; padding: 10px; border-radius: 5px; " \
        "background-color:#{payment_status['color']}'>#{payment_status['label']}</a>"
    end
    @reglements.each do |reglement|
      unless reglement["cashing_date"].nil?
        reglement["cashing_date"] =
          reglement["cashing_date"].to_date.strftime("%d/%m/%Y").to_s
      end
    end

    mail(to: user.email, subject: default_i18n_subject(name: name))
  end

  def liquid_assigns
    {
      "school_logo" => school_logo_html,
      "first_name" => @user.first_name.capitalize,
      "last_name" => @user.last_name.capitalize,
      "school_link" => get_button_school_link,
      "reglements" => @reglements
    }
  end
end

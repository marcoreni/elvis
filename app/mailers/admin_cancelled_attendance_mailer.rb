# frozen_string_literal: true

# require_relative 'liquid_drops/activity_drop'
require_relative "liquid_drops/activity_instance_drop"

class AdminCancelledAttendanceMailer < ApplicationMailer
  prepend_view_path NotificationTemplate.resolver

  def cancelled_attendance(activity_instance, student)
    name = Parameter.get_value("app.name")
    @user = student
    @activity_instance = LiquidDrops::ActivityInstanceDrop.new(activity_instance.as_json(include: {
                                                                                           activity: {
                                                                                             include: {
                                                                                               activity_ref: {},
                                                                                               teacher: {}
                                                                                             }
                                                                                           },
                                                                                           time_interval: {}
                                                                                         }))

    User.where(is_admin: true).each do |admin|
      mail(to: admin.email, subject: default_i18n_subject(name: name))
    end
  end

  def liquid_assigns
    {
      "school_logo" => school_logo_html,
      "first_name" => @user.first_name.capitalize,
      "last_name" => @user.last_name.capitalize,
      "activity_instance" => @activity_instance,
      "school_link" => get_button_school_link
    }
  end
end

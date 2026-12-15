# frozen_string_literal: true

require_relative "liquid_drops/application_drop"
require_relative "liquid_drops/activity_drop"

class DroppletTestMailer < LayoutMailer
  # Dev-only manual QA tool (see /rails/mailers), never called from app code. No file-based
  # view exists for this mailer; the implicit template is a NotificationTemplate DB row keyed
  # by path "dropplet_test_mailer/dropplet_test" (see Panoramic::Resolver / liquid-rails), not
  # seeded in db/seeds.rb. Renaming is safe for the repo, but if you created such a row locally
  # to test this mailer, rename its `path` to match.
  def dropplet_test(user, _token, application, activity)
    @application = LiquidDrops::ApplicationDrop.new(application.as_json(include: { user: {}, season: {} }))
    @activity = LiquidDrops::ActivityDrop.new(activity.as_json(include: { activity_ref: {}, teacher: {}, room: {},
                                                                          time_interval: {} }))
    # @user_drop = DynamicDrop.new(user)

    # puts activity.as_json(include: {activity_ref: {}, teacher: {}, room: {}, time_interval: {}}).awesome_inspect
    # puts "========================================="
    # puts application.as_json(include: {user: {}, season: {}}).awesome_inspect

    mail(to: user.email, subject: "Test Dropplet Liquid")
  end
end

# frozen_string_literal: true

class DroppletTestPreview < ActionMailer::Preview
  def dropplet_test
    user = User.last
    token = user.reset_password_token || "fake_token"
    application = ActivityApplication.last
    activity = Activity.last

    # mail
    DroppletTestMailer.dropplet_test(user, token, application, activity)
  end
end

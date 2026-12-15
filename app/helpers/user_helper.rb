# frozen_string_literal: true

module UserHelper
  def username(user)
    "#{user.first_name} #{user.last_name}"
  end
end

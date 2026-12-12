# frozen_string_literal: true

require_relative "base_listener" # frozen_string_literal: true

class UserListener < BaseListener
  def self.subscribe
    event_ids ||= []

    event_ids << EventHandler.user.create.subscribe(true) do |sender:, args:|
      # `next`, not `break`: this runs async via Proc#call, where `break` raises LocalJumpError.
      next if args[:controller_params].nil?

      ctr_params = args[:controller_params].as_json

      user = args[:model]

      if ctr_params&.fetch("user", nil)&.fetch(
        "confirm", nil
      ) || ctr_params&.fetch(
        "confirm", nil
      )
        EventHandler.notification.user_created.trigger(sender: sender,
                                                       args: args)
      end

      Adhesions::CreateAdhesion.new(user.id).execute if ctr_params&.fetch("user", nil)&.fetch("adherent", nil)
    end
  end
end

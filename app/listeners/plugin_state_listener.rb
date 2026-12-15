# frozen_string_literal: true

require_relative "base_listener"

class PluginStateListener < BaseListener
  def self.subscribe
    event_ids ||= []

    event_ids << EventHandler.plugins_state.changed.subscribe(async: true) do |sender:, args:|
      plugins = Plugin.where(id: args[:plugin_ids])

      plugins.each do |plugin|
        event_group_name = plugin.name.start_with?("plugin_") ? plugin.name : plugin.name.prepend("plugin_")
        event_name = plugin.activated_at.nil? ? :deactivated : :activated

        EventHandler.send(event_group_name).send(event_name).trigger(
          sender: self.class.name,
          args: plugin.as_json.except("id", "download_gem_link", "partial", "hidden")
        )
      end
    end
  end
end

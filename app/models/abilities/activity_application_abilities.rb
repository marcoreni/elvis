# frozen_string_literal: true

module Abilities
  class ActivityApplicationAbilities
    class << self
      # define the abilities to a teacher to edit assigned activity applications
      # only for the current season and the season open for applications
      # @param [CanCan::Ability] ability
      # @param [User] teacher
      def teacher_can_edit_assigned_for_current_season(ability, teacher)
        # cached for a very short time => cache opnly for multiple call in the same request
        user_activity_ref_ids = Elvis::CacheUtils.cache_block_if_enabled("user_activity_ref_ids_#{teacher.id}",
                                                                         expires_in: 1.minutes) do
          teacher.activity_refs.pluck(:id)
        end

        ability.can [:read, :edit], ActivityApplication, true do |activity_application|
          teacher_season_ids.include?(activity_application.season_id) &&
            activity_application_concern_any_activity_ref?(activity_application, user_activity_ref_ids)
        end
      end

      # seasons whose applications an assigned teacher may access
      def teacher_season_ids
        [Season.current&.id, Season.current_apps_season&.id].compact.uniq
      end

      def activity_application_concern_any_activity_ref?(activity_application, user_activity_ref_ids)
        cache_key = "desired_activity_activity_ref_ids_#{activity_application.id}"
        desired_activity_activity_ref_ids = Elvis::CacheUtils.cache_block_if_enabled(cache_key) do
          activity_application.desired_activities.pluck(:activity_ref_id)
        end

        desired_activity_activity_ref_ids.any? { |daarid| user_activity_ref_ids.any? { |aid| aid == daarid } }
      end
    end
  end
end

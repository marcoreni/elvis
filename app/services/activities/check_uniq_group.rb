# frozen_string_literal: true

module Activities
  class CheckUniqGroup
    def initialize(group_name, teacher, time_interval)
      @group_name = group_name
      @teacher = teacher
      @season = Season.from_interval(time_interval).first
    end

    # rubocop:disable Naming/PredicateMethod -- `execute` is this app's standard service-object
    # entry point (shared by ~34 services under app/services), not a plain predicate; the boolean
    # return here is incidental to that convention.
    def execute
      Activity
        .includes(teachers_activities: :teacher)
        .joins(:time_interval)
        .where({ time_intervals: { start: (@season.start..@season.end) } })
        .where(teachers_activities: { teacher: @teacher })
        .where(group_name: @group_name)
        .empty?
    end
    # rubocop:enable Naming/PredicateMethod
  end
end

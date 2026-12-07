# frozen_string_literal: true

module SeasonHelpers
  def build_season(is_current:, start: Date.current, next_season_id: nil)
    Season.create!(
      label: "Saison #{start.year}-#{start.year + 1}",
      start: start,
      end: start + 10.months,
      is_current: is_current,
      next_season_id: next_season_id,
      opening_date_for_applications: start - 2.months,
      opening_date_for_new_applications: start - 1.month,
      closing_date_for_applications: start + 2.months
    )
  end
end

RSpec.configure do |config|
  config.include SeasonHelpers
end

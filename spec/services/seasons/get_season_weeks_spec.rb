# frozen_string_literal: true

require "rails_helper"

# Regression coverage for a Season.current-is-nil crash found alongside the one documented in
# docs/KnownIssues.md for StudentEvaluations::GetEvaluationWeeks: #execute called season.end
# unconditionally on Season.current's result, raising NoMethodError when there is no current
# season at all (e.g. a fresh install, or every season deleted). #execute now returns {} instead.
RSpec.describe Seasons::GetSeasonWeeks do
  def build_season(is_current:, start: Date.current)
    Season.create!(
      label: "Saison #{start.year}-#{start.year + 1}",
      start: start,
      end: start + 10.months,
      is_current: is_current,
      opening_date_for_applications: start - 2.months,
      opening_date_for_new_applications: start - 1.month,
      closing_date_for_applications: start + 2.months
    )
  end

  describe "#execute" do
    it "returns {} instead of raising when there is no current season" do
      expect(Season.current).to be_nil

      expect(described_class.new.execute).to eq({})
    end

    it "builds the weeks hash up to the current season's end when a current season exists" do
      build_season(is_current: true, start: Date.current)

      result = described_class.new.execute

      expect(result).to be_present
      expect(result.keys).to include(Date.current.year)
    end
  end
end

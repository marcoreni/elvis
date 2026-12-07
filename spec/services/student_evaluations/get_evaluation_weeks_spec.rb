# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md's "Season.next / Season.current can still crash a
# few rarely-reached, low-priority spots": #execute already nil-guarded Season.next, but its
# fallback (current_season.end.year) crashed with NoMethodError when Season.current was ALSO nil
# (no season at all, e.g. a fresh install). #execute now returns {} in that case instead.
RSpec.describe StudentEvaluations::GetEvaluationWeeks do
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

  describe "#execute" do
    it "returns {} instead of raising when there is no season at all" do
      expect(Season.next).to be_nil
      expect(Season.current).to be_nil

      expect(described_class.new.execute).to eq({})
    end

    it "keys the weeks off the next season's year when a next season exists" do
      current_season = build_season(is_current: true, start: Date.new(2026, 9, 1))
      next_season = build_season(is_current: false, start: Date.new(2027, 9, 1))
      current_season.update!(next_season_id: next_season.id)

      result = described_class.new.execute

      expect(result).to be_present
      expect(result.keys).to eq([2027])
    end

    it "falls back to the current season's end year when there is no next season" do
      build_season(is_current: true, start: Date.new(2026, 9, 1))

      result = described_class.new.execute

      expect(result).to be_present
      expect(result.keys).to eq([2027]) # current_season.end is start + 10 months -> June 2027
    end
  end
end

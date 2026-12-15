# frozen_string_literal: true

require "rails_helper"

RSpec.describe TimeInterval, type: :model do
  describe ".with_teacher" do
    let(:teacher) { FactoryBot.create(:user, email: "time-interval-with-teacher@example.com", is_teacher: true) }
    let(:planning) { Planning.create!(user: teacher) }
    let!(:time_interval) do
      TimeInterval.create!(start: 1.day.from_now.change(hour: 9), end: 1.day.from_now.change(hour: 10)).tap do |ti|
        planning.time_intervals << ti
      end
    end

    it "returns the intervals linked to the teacher's plannings" do
      expect(TimeInterval.with_teacher(teacher.id)).to include(time_interval)
    end

    # Regression for the KnownIssues.md entry: `0` is the real fallback `teacher_id` sent by
    # ActivityDetailsModal.jsx's constructor when no teacher is assigned. The scope used to call
    # `User.find(teacher_id)`, raising `ActiveRecord::RecordNotFound` instead of matching nothing.
    it "returns an empty relation for a teacher_id of 0 instead of raising" do
      expect { TimeInterval.with_teacher(0) }.not_to raise_error
      expect(TimeInterval.with_teacher(0)).to be_empty
    end

    it "returns an empty relation for any teacher_id with no matching planning" do
      expect(TimeInterval.with_teacher(teacher.id + 1)).to be_empty
    end

    # Regression for a footgun spotted in review: `where(user_id: nil)` would otherwise match
    # every planning with no assigned user at all, rather than matching nothing for a `nil`
    # teacher_id. Coercing with `.to_i` routes `nil` through the same "no real teacher" path as
    # the `0` fallback above instead of accidentally becoming a `user_id IS NULL` lookup.
    it "returns an empty relation for a nil teacher_id, even when a planning has no user" do
      unassigned_planning = Planning.create!(user: nil)
      unassigned_interval = TimeInterval.create!(start: 1.day.from_now.change(hour: 14),
                                                 end: 1.day.from_now.change(hour: 15))
      unassigned_planning.time_intervals << unassigned_interval

      expect(TimeInterval.with_teacher(nil)).to be_empty
    end
  end

  context "when the season begins on Monday and the time interval is the first day of the season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-09-04".to_datetime.in_time_zone,
          end: "2024-06-30".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-09-04T09:00:00".to_datetime.in_time_zone,
          end: "2023-09-04T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-04T09:00:00".to_datetime.in_time_zone)
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-04T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Monday and when the time interval is in the middle of the season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-09-04".to_datetime.in_time_zone,
          end: "2024-06-30".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-09-12T09:00:00".to_datetime.in_time_zone,
          end: "2023-09-12T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-05T09:00:00".to_datetime.in_time_zone)
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-05T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Monday and when the time interval is past the end of season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-09-04".to_datetime.in_time_zone,
          end: "2024-06-30".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2024-09-12T09:00:00".to_datetime.in_time_zone, # thursday
          end: "2024-09-12T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-07T09:00:00".to_datetime.in_time_zone) # first thursday of the season
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-07T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Monday and when the time interval is before the start of season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-09-04".to_datetime.in_time_zone,
          end: "2024-06-30".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-08-31T09:00:00".to_datetime.in_time_zone, # thursday
          end: "2023-08-31T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-07T09:00:00".to_datetime.in_time_zone) # first thursday of the season
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-07T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Tuesday and the time interval is the first day of the season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-09-05".to_datetime.in_time_zone,
          end: "2024-06-30".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-09-05T09:00:00".to_datetime.in_time_zone,
          end: "2023-09-05T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-05T09:00:00".to_datetime.in_time_zone)
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-05T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Tuesday and when the time interval is on Tuesday in the middle of the season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-09-05".to_datetime.in_time_zone,
          end: "2024-06-30".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-09-12T09:00:00".to_datetime.in_time_zone,
          end: "2023-09-12T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-05T09:00:00".to_datetime.in_time_zone)
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-05T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Tuesday and when the time interval is on Monday in the middle of the season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-09-05".to_datetime.in_time_zone,
          end: "2024-06-30".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-09-18T09:00:00".to_datetime.in_time_zone,
          end: "2023-09-18T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-11T09:00:00".to_datetime.in_time_zone)
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-11T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Monday and when the time interval is past the end of season" do
    describe "#convert_to_first_week_of_season" do
      let(:season) do
        Season.new(
          start: "2023-08-31".to_datetime.in_time_zone,
          end: "2024-05-31".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-08-28T09:00:00".to_datetime.in_time_zone, # thursday
          end: "2023-08-28T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-04T09:00:00".to_datetime.in_time_zone) # first thursday of the season
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-04T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  context "when the season begins on Monday and when the time interval is before the start of season" do
    describe "#convert_to_first_week_of_season without ensure_day_in_season" do
      let(:season) do
        Season.new(
          start: "2023-08-31".to_datetime.in_time_zone,
          end: "2024-05-31".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-08-28T09:00:00".to_datetime.in_time_zone, # thursday
          end: "2023-08-28T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season, ensure_day_in_season: false)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-08-28T09:00:00".to_datetime.in_time_zone) # first thursday of the season
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-08-28T10:00:00".to_datetime.in_time_zone)
      end
    end

    describe "#convert_to_first_week_of_season with ensure_day_in_season" do
      let(:season) do
        Season.new(
          start: "2023-08-31".to_datetime.in_time_zone,
          end: "2024-05-31".to_datetime.in_time_zone
        )
      end
      let(:time_interval) do
        TimeInterval.new(
          start: "2023-08-28T09:00:00".to_datetime.in_time_zone, # thursday
          end: "2023-08-28T10:00:00".to_datetime.in_time_zone
        )
      end

      before do
        time_interval.convert_to_first_week_of_season(season, ensure_day_in_season: true)
      end

      it "modifies the start date correctly" do
        expect(time_interval.start).to eq("2023-09-04T09:00:00".to_datetime.in_time_zone) # first thursday of the season
      end

      it "modifies the end date correctly" do
        expect(time_interval.end).to eq("2023-09-04T10:00:00".to_datetime.in_time_zone)
      end
    end
  end

  # Regression for the `Range#include?` -> `Range#cover?` deprecation fix: matching the season
  # whose (start..end) range covers the time interval's start date is the one behavioral point
  # that change touches, so this exercises the season-found and no-season-found cases directly.
  describe "#generate_over_season" do
    let!(:season) do
      Season.create!(
        label: "Saison de test generate_over_season",
        start: Date.new(2024, 9, 1),
        end: Date.new(2025, 6, 30),
        is_current: false,
        opening_date_for_applications: Date.new(2024, 7, 1),
        opening_date_for_new_applications: Date.new(2024, 8, 1),
        closing_date_for_applications: Date.new(2024, 10, 1)
      )
    end

    it "finds the season covering the interval's start and generates one instance per matching weekday" do
      time_interval = TimeInterval.create!(
        start: "2024-09-02T09:00:00".to_datetime.in_time_zone, # Monday, within the season
        end: "2024-09-02T10:00:00".to_datetime.in_time_zone
      )

      intervals = time_interval.generate_over_season(exclude_bank_holidays: false, only_from_now_on: false)

      expect(intervals).not_to be_empty
      expect(intervals).to all(satisfy { |i| i[:start].monday? })
    end

    it "returns an empty array when no season covers the interval's start" do
      time_interval = TimeInterval.create!(
        start: "1999-01-01T09:00:00".to_datetime.in_time_zone,
        end: "1999-01-01T10:00:00".to_datetime.in_time_zone
      )

      expect(time_interval.generate_over_season).to eq([])
    end
  end
end

# frozen_string_literal: true

# == Schema Information
#
# Table name: time_intervals
#
#  id           :bigint           not null, primary key
#  start        :datetime
#  end          :datetime
#  created_at   :datetime         not null
#  updated_at   :datetime         not null
#  kind         :string
#  is_validated :boolean          default(FALSE)
#

class TimeInterval < ApplicationRecord
  # ===========
  # kind
  # ===========
  #   * c = cours
  #   * p = disponibilité
  #   * e = évaluation
  #   * o = option
  #   * d = disponibilité (obsolète)
  # ===========

  #  Si le time_interval appartient a une demande d'inscription
  has_one :desired_time_interval

  #  Si le time_interval appartient à un planning
  has_many :time_slots, dependent: :destroy
  has_many :plannings, through: :time_slots

  # pratice
  has_one :practice_session

  has_one :activity
  has_one :activity_instance

  has_one :evaluation_appointment

  belongs_to :room, optional: true

  has_one :comment, as: :commentable, dependent: :destroy

  has_many :time_interval_preferences, dependent: :destroy

  scope :in_room, ->(room_id) { joins(:activity_instance).where("activity_instances.room_id = ?", room_id) }
  scope :with_teacher, ->(teacher_id) { joins(:plannings).where(plannings: { user_id: teacher_id.to_i }) }

  # renvoie les time_interval qui concernent la saison passée en argument
  scope :for_season, lambda { |season|
    where(
      "tstzrange(?, ?, '[]') @> tstzrange(time_intervals.start, time_intervals.end, '[]')",
      season.first_week_date,
      season.end
    )
  }

  scope :evaluation, -> { where(kind: "e") }

  scope :validated, -> { where(is_validated: true) }
  scope :available, -> { where(is_validated: false) }
  scope :practice, -> { where(kind: "practice") }

  after_destroy :unlink_dependencies

  def self.class_name_gender
    :M
  end

  # Safe field allowlist for a `User` nested anywhere inside `planning_include_tree`. Plain
  # `as_json` (unlike `UserSerializer`, which this tree deliberately bypasses to reach real
  # associations AMS doesn't model -- see `planning_include_tree`'s own comment) has no built-in
  # field curation: with no `only:`/`except:` it dumps every column, including
  # `authentication_token` (a live, always-populated session credential --
  # `User#ensure_authentication_token`, `SessionsController#create`) plus other PII
  # (`email`, `is_admin`, `handicap_description`, ...). Mirrors `UserSerializer`'s own attribute
  # list (minus its computed `activity_refs`, not needed by any consumer of this tree) and the
  # `except:` pattern already used wherever else this codebase serializes a raw `User` (e.g.
  # `rooms_controller.rb`, `teachers_controller.rb`, `find_students.rb`).
  PLANNING_SAFE_USER_FIELDS = %i[id first_name last_name adherent_number birthday is_teacher].freeze

  # Nested `as_json(include:)` tree for the planning calendar (PlanningController#get_intervals and
  # the sibling actions/controllers that feed the same planning/Planning React component --
  # ActivityDetailsModal, TimeInterval, TimeIntervalHelpers read this exact shape). Deliberately
  # omits `activity.time_interval`: that back-edge is what closes the TimeInterval <->
  # activity_instance <-> Activity cycle in the data (an activity_instance's time_interval can be
  # the same record as its activity's own time_interval -- see Activity#create_instances's
  # duplicate-avoidance check), which recurses forever under the app-wide
  # `default_includes = "**"` (config/initializers/active_model_serializer.rb) if serialized via
  # ActiveModelSerializers.
  #
  # Every nested `User` node is scoped to PLANNING_SAFE_USER_FIELDS -- see that constant's comment.
  def self.planning_include_tree
    {
      comment: {},
      activity_instance: {
        include: {
          student_attendances: {},
          activity: {
            include: {
              activity_ref: {},
              students: {},
              options: {
                include: {
                  desired_activity: {
                    include: {
                      activity_application: {
                        include: { user: { only: PLANNING_SAFE_USER_FIELDS } }
                      }
                    }
                  }
                }
              },
              users: {
                only: PLANNING_SAFE_USER_FIELDS,
                include: {
                  levels: {
                    include: %i[activity_ref evaluation_level_ref]
                  }
                }
              },
              room: {},
              location: {},
              teacher: { only: PLANNING_SAFE_USER_FIELDS }
            }
          },
          room: {},
          cover_teacher: { only: PLANNING_SAFE_USER_FIELDS },
          inactive_students: { only: PLANNING_SAFE_USER_FIELDS }
        }
      },
      evaluation_appointment: {
        include: {
          student: { only: PLANNING_SAFE_USER_FIELDS },
          teacher: { only: PLANNING_SAFE_USER_FIELDS },
          activity_ref: {}
        }
      }
    }
  end

  def teacher
    planning =
      plannings
      .includes(:user)
      .where({ users: { is_teacher: true } })
      .first

    planning&.user
  end

  def generate_over_season(exclude_bank_holidays: false, only_from_now_on: true)
    intervals = []
    season = Season.all.select { |s| (s.start..s.end).cover?(start) }.first

    return [] if season.nil?

    season_start = season.start.to_date
    season_end = season.end.to_date

    if only_from_now_on
      today = Date.today
      season_start = today if today > season_start
    end

    cwday = start.to_date.cwday
    # We first generate all the corresponding dates over the season
    date_instances = (season_start..(season_end - 1.day)).to_a.select { |date| date.cwday == cwday }

    # We need to remove all that are holidays
    holiday_dates = if exclude_bank_holidays
                      season.holidays.reject { |h| h.kind == "bank" }.map(&:date)
                    else
                      season.holidays.map(&:date)
                    end

    date_instances = date_instances.reject { |instance| holiday_dates.include? instance }

    #  To obtain the time_intervals, we map the dates to objects with start & end
    date_instances.each do |d|
      start = self.start.to_datetime
      end_date = self.end.to_datetime

      intervals << {
        start: start.change({ year: d.year, month: d.month, day: d.day }),
        end: end_date.change({ year: d.year, month: d.month, day: d.day })
      }
    end

    intervals
  end

  def change_start_and_end(new_start, new_end)
    self.start = start.change(year: new_start.year, month: new_start.month, day: new_start.day,
                              hour: new_start.hour, min: new_start.min)
    self.end = self.end.change(year: new_end.year, month: new_end.month, day: new_end.day, hour: new_end.hour,
                               min: new_end.min)
  end

  def generate_for_rest_of_season
    generate_over_season(exclude_bank_holidays: true, only_from_now_on: false).select { |ti| ti[:start] >= start }
  end

  def contains?(date)
    date.between?(start, self.end)
  end

  def check_for_conflict(teacher, room)
    season = Season.from_interval(self).first

    holiday_dates = season.holidays.map(&:date)

    room_conflict = overlap_room(room.id)
    teacher_conflict = overlap_teacher(teacher.id)

    holiday_conflict = holiday_dates.include?(start.to_date)

    if !room_conflict.nil?
      "room"
    elsif !teacher_conflict.nil?
      "teacher"
    elsif holiday_conflict
      "holiday"
    else
      false
    end
  end

  def overlap_room(room_id)
    potential_overlaps = TimeInterval.in_room(room_id)

    season = Season.from_interval(self).first

    potential_overlaps = potential_overlaps.where(start: (season.start..season.end)) unless season.nil?

    potential_overlaps.find do |suspect|
      overlap_in_any_way?(suspect)
    end
  end

  def overlap_room_over_weeks(teacher_id, from_date, to_date)
    from_date = Time.zone.at(from_date.to_time.to_i)
    to_date = Time.zone.at(to_date.to_time.to_i)

    overlap = nil

    # on génère tous les intervalles en excluant les jours fériés et les vacances scolaires
    tis = generate_over_season(exclude_bank_holidays: true, only_from_now_on: false)

    # on vérifie la disponibilité du prof sur chacun des intervalles
    tis.each do |_ti|
      next unless _ti[:start] >= from_date && _ti[:end] <= to_date

      ti = TimeInterval.new(start: _ti[:start], end: _ti[:end])
      overlap = ti.overlap_room(teacher_id)

      # on s'arrête dès qu'on a trouvé une indisponibilité
      break if overlap
    end

    overlap
  end

  def overlap_teacher(teacher_id)
    season = Season.from_interval(self).first

    potential_overlaps = TimeInterval.with_teacher(teacher_id).where(is_validated: true)

    potential_overlaps = potential_overlaps.where(start: (season.start..season.end)) unless season.nil?

    potential_overlaps.find do |suspect|
      overlap_in_any_way?(suspect)
    end
  end

  def overlap_teacher_over_weeks(teacher_id, from_date, to_date)
    overlap = nil

    # on génère tous les intervalles en excluant les jours fériés et les vacances scolaires
    tis = generate_over_season(exclude_bank_holidays: true, only_from_now_on: false)

    # on vérifie la disponibilité du prof sur chacun des intervalles
    tis.each do |_ti|
      next unless _ti[:start] >= from_date && _ti[:end] <= to_date

      ti = TimeInterval.new(start: _ti[:start], end: _ti[:end])
      overlap = ti.overlap_teacher(teacher_id)

      # on s'arrête dès qu'on a trouvé une indisponibilité
      break if overlap
    end

    overlap
  end

  def overlap_in_any_way?(int)
    return false if int.id == id

    #  First we extract the time from the intervals
    self_start = start
    self_end = self.end
    self_iso = start.wday
    int_start = int.start
    int_end = int.end
    int_iso = int.start.wday

    #  Then we check if the two intervals overlap in any way.
    # In our case, a matching starting OR ending time do not
    # correspond to an overlap.
    self_iso == int_iso && self_start < int_end && int_start < self_end
  end

  def overlap_completely?(int)
    # First we extract the time from the intervals
    self_start = start.in_time_zone("Europe/Paris").strftime("%H:%M")
    self_end = self.end.in_time_zone("Europe/Paris").strftime("%H:%M")
    self_iso = start.wday

    int_start = int.start.in_time_zone("Europe/Paris").strftime("%H:%M")
    int_end = int.end.in_time_zone("Europe/Paris").strftime("%H:%M")
    int_iso = int.start.wday

    # Then we check if the interval (self) completely "wraps" the compared interval (int).
    # In this case, the starting or ending times can (and should) be identical.
    self_iso == int_iso && self_start <= int_start && self_end >= int_end
  end

  # Performs a difference between two intervals
  # 4 cases can be identified for this operation:
  #   1- base interval covers cutting interval
  #   2- base interval overlaps with cutting interval
  #   3- base interval doesn't overlap with cutting interval
  #   4- cutting interval covers base interval
  def difference(int)
    # case 1
    if overlap_completely?(int)
      # base interval is cut in two
      #   |___________|
      # -     |___|     FULL COVERING
      # = |___| + |___|
      [
        TimeInterval.new(start: start, end: int.start),
        TimeInterval.new(start: int.end, end: self.end)
      ]
    elsif int.overlap_completely?(self)
      # we return empty interval,
      # because base interval has been completely cut
      #       |___|
      # - |___________| FULLY COVERED
      # = Ø (empty interval)
      []
    elsif overlap_in_any_way?(int)
      # check which part of interval is overlapping
      #      |___________|
      # - |_____|           LEFT OVERLAP
      # =       |________|
      # ++++++++++++++++++++++++++++++++++++++++
      #   |___________|
      # -        |_______| RIGHT OVERLAP
      # = |______|
      overlap_left = int.end <= self.end
      res_start = overlap_left ? int.end : start
      res_end = overlap_left ? self.end : int.start

      [TimeInterval.new(start: res_start, end: res_end)]
    else
      # no overlap, interval is untouched
      #   |___|
      # -        |_______| NO OVERLAP
      # = |___|
      [self]
    end
  end

  def matching_intervals(act_ref, busy = TimeInterval.none, season)
    # On prend la liste des intervalles inclus dans le créneau de dispo,
    # tout en filtrant les intervalles déjà pris par une activité
    query = TimeInterval
            .validated
            .where(start: (season.start..season.end))
            .joins(:activity)

    query = if act_ref.activity_type == "child"
              query.where(activity: { activity_ref_id: act_ref.id })
            else
              query
                .joins({ activity: :activity_ref })
                .where(activity: { activity_refs: { activity_ref_kind_id: act_ref.activity_ref_kind_id } })
            end

    query.to_a.select do |i|
      to_iso.overlap_completely?(i.to_iso) &&
        busy.find_index { |b| i.to_iso.overlap_in_any_way?(b.to_iso) }.nil?
    end
  end

  def iso_equal?(other)
    start.wday == other.start.wday &&
      start.hour == other.start.hour &&
      start.min == other.start.min &&
      self.end.wday == other.end.wday &&
      self.end.hour == other.end.hour &&
      self.end.min == other.end.min
  end

  ISO_YEAR = 2000
  ISO_WEEK = 1

  # Get a week independent time interval
  # So that only time parts (hour, minute, second...)
  # in overlap methods.
  # (set same year and week for all iso intervals)
  def to_iso
    iso_start_date = Date.strptime("#{ISO_YEAR}-#{ISO_WEEK}-#{start.wday}", "%G-%W-%w")
    iso_end_date = Date.strptime("#{ISO_YEAR}-#{ISO_WEEK}-#{self.end.wday}", "%G-%W-%w")
    DateTime.now.wday
    iso_start = start.change(year: iso_start_date.year, month: iso_start_date.month, day: iso_start_date.day)
    iso_end = self.end.change(year: iso_end_date.year, month: iso_end_date.month, day: iso_end_date.day)

    TimeInterval.new(start: iso_start, end: iso_end)
  end

  def convert_to_first_week_of_season(season, ensure_day_in_season: true)
    return if activity || activity_instance

    new_start = season.start.beginning_of_week + (start.wday - 1).days + start.hour.hours + start.min.minutes
    new_end = season.start.beginning_of_week + (self.end.wday - 1).days + self.end.hour.hours + self.end.min.minutes

    new_start += 1.week if new_start < season.start && ensure_day_in_season
    new_end += 1.week if new_end < season.start && ensure_day_in_season

    self.start = new_start
    self.end = new_end
  end

  def unlink_dependencies
    appointment = EvaluationAppointment.find_by(time_interval_id: id)
    appointment&.update({ time_interval_id: nil, teacher_id: nil })
  end

  def check_and_adjust_range(from_date, to_date)
    season = Season.from_interval(self).first
    # convert_to_first_week_of_season(season)

    if from_date
      from_date = season.start if from_date < season.start || from_date > season.end
    else
      from_date = season.start
    end

    if to_date
      to_date = season.end if to_date < season.start || to_date > season.end
    else
      to_date = season.end
    end

    { from_date: from_date, to_date: to_date }
  end

  # is other intervals sticker to self (end or start)
  def sticked?(other)
    self.end == other.start || other.end == start
  end

  # Fusionne l'intervalle avec un autre intervalle s'ils sont adjacents
  # @return [TimeInterval] un nouvel intervalle fusionné ; nil s'ils ne sont pas adjacents
  def merge_sticked(other)
    return nil unless sticked?(other)

    new_interval = TimeInterval.new

    new_interval.start = other.start > start ? start : other.start
    new_interval.end = other.end > self.end ? other.end : self.end

    new_interval
  end

  # Fusionne les intervalles qui sont adjacents
  # @param [Array<TimeInterval>] intervals tableau d'intervalles à fusionner
  # @return [Array<TimeInterval>] un nouveau tableau d'intervalles dont les intervalles adjacents ont été fusionnés
  def self.merge_sticked(intervals)
    while intervals.any? { |ti| intervals.any? { |ti2| ti.sticked?(ti2) } }
      merged = intervals.map do |interval|
        intervals.map { |ava| interval.merge_sticked(ava) }.filter(&:present?).uniq
      end.flatten.uniq { |av| av.start + av.end }

      intervals = intervals.filter { |av| merged.none? { |ava| ava.overlap_completely?(av) } } + merged
    end
    intervals
  end
end

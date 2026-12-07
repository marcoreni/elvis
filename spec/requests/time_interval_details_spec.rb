# frozen_string_literal: true

require "rails_helper"

# Regression coverage for a security fix in the same category as PR #172
# (TimeInterval::PLANNING_SAFE_USER_FIELDS / TimeInterval.planning_include_tree): every nested
# `User` node in TimeIntervalController#details' `as_json(include: {...})` tree (GET
# /time_interval/:id) was unscoped, so plain as_json's default behaviour -- dump every column --
# leaked authentication_token (and other PII) for any User reachable from an activity/instance:
# activity.teacher, activity.teachers_activities.teacher, activity.users,
# activity.options.desired_activity.activity_application.user, activity_instance.cover_teacher,
# activity_instance.student_attendances.user, activity_instance.teachers_activity_instances.teacher,
# plus the `methods: :inactive_students` entry, which sits outside the `include:` tree entirely and
# so got zero scoping regardless of what the tree around it declared. Any authenticated user (no
# admin/role check on this action) could hit this route.
#
# (`methods: :potential_covering_teachers`, the other entry in that list, is NOT part of this fix:
# ActivityInstance#potential_covering_teachers already ends in `.map(&:id)` -- it returns plain
# integer ids, nothing to scope -- so it stays under `methods:` unchanged.)
#
# Fixed by scoping every one of those `User` nodes to TimeInterval::PLANNING_SAFE_USER_FIELDS and
# moving `inactive_students` into `include:` with its own `only:` (same mechanism as PR #172).
RSpec.describe "GET /time_interval/:id (TimeIntervalController#details)", type: :request do
  include Devise::Test::IntegrationHelpers

  # Season.current caches in Rails.cache, a real FileStore in the test env that DatabaseCleaner's
  # rollback does not touch -- same guard as other request specs touching Season. Needed here
  # because User#activity_application (called while serializing activity.users.activity_application,
  # pre-existing behavior, not part of this fix) looks up Season.current.id.
  around do |example|
    Rails.cache.delete("current_season")
    example.run
    Rails.cache.delete("current_season")
  end

  let(:admin) { FactoryBot.create(:user, email: "time-interval-details-admin@example.com", is_admin: true) }

  let!(:season) do
    Season.create!(
      label: "2025-2026",
      start: 2.years.ago, end: 1.year.from_now,
      opening_date_for_applications: 3.years.ago,
      opening_date_for_new_applications: 30.months.ago,
      closing_date_for_applications: 6.months.from_now,
      is_current: true
    )
  end

  let(:location) { Location.create!(label: "Batiment details spec") }
  let(:room) { Room.create!(label: "Salle details spec", location: location) }
  let(:activity_ref_kind) { FactoryBot.create(:activity_ref_kind) }
  let(:activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind) }

  let!(:lesson_interval) do
    TimeInterval.create!(start: 4.days.from_now.change(hour: 10), end: 4.days.from_now.change(hour: 11),
                         kind: "c", is_validated: true)
  end
  let!(:activity) do
    Activity.create!(time_interval: lesson_interval, activity_ref: activity_ref, room: room, location: location)
  end

  let!(:main_teacher) do
    FactoryBot.create(:user, email: "details-main-teacher@example.com", first_name: "Main", last_name: "Teacher",
                             is_teacher: true)
  end
  let!(:cover_teacher) do
    FactoryBot.create(:user, email: "details-cover-teacher@example.com", first_name: "Cover", last_name: "Teacher",
                             is_teacher: true)
  end
  let!(:potential_teacher) do
    FactoryBot.create(:user, email: "details-potential-teacher@example.com", first_name: "Potential",
                             last_name: "Teacher", is_teacher: true)
  end

  let!(:activity_instance) do
    ActivityInstance.create!(time_interval: lesson_interval, activity: activity, room: room, location: location,
                             cover_teacher: cover_teacher)
  end

  let!(:student) do
    FactoryBot.create(:user, email: "details-student@example.com", first_name: "Active", last_name: "Student")
  end
  let!(:inactive_student) do
    FactoryBot.create(:user, email: "details-inactive-student@example.com", first_name: "Inactive",
                             last_name: "Student")
  end
  let!(:optional_student) do
    FactoryBot.create(:user, email: "details-optional-student@example.com", first_name: "Optional",
                             last_name: "Student")
  end

  before do
    sign_in admin

    TeachersActivity.create!(teacher: main_teacher, activity: activity, is_main: true)
    TeachersActivityInstance.create!(teacher: main_teacher, activity_instance: activity_instance, is_main: true)
    TeachersActivityRef.create!(user: potential_teacher, activity_ref: activity_ref)

    Student.create!(user: student, activity: activity)
    StudentAttendance.create!(user: student, activity_instance: activity_instance, attended: 1)

    # Makes `inactive_student` inactive for `lesson_interval` -- same fixture shape as
    # ActivityInstance#inactive_students' own PR #172 regression spec.
    Student.create!(user: inactive_student, activity: activity)
    inactive_application = ActivityApplication.create!(
      user: inactive_student,
      activity_application_status: ActivityApplicationStatus::ACTIVITY_ATTRIBUTED,
      begin_at: lesson_interval.start + 1.day
    )
    DesiredActivity.create!(activity_ref: activity_ref, activity_application: inactive_application,
                            activity: activity)

    # An optional student, reachable via activity.options.desired_activity.activity_application.user.
    optional_application = ActivityApplication.create!(
      user: optional_student,
      activity_application_status: ActivityApplicationStatus::ACTIVITY_ATTRIBUTED,
      begin_at: lesson_interval.start - 1.day
    )
    optional_desired_activity = DesiredActivity.create!(activity_ref: activity_ref,
                                                        activity_application: optional_application)
    Option.create!(activity: activity, desired_activity: optional_desired_activity)
  end

  def fetch_details
    get "/time_interval/#{lesson_interval.id}"
    JSON.parse(response.body)
  end

  it "returns 200 and reaches every fixture (sanity check before the field-scoping assertions)" do
    body = fetch_details

    expect(response).to have_http_status(:ok)

    activity_json = body.dig("activity_instance", "activity")
    expect(activity_json["teacher"]["id"]).to eq(main_teacher.id)
    expect(activity_json["teachers_activities"].map { |ta| ta["user_id"] }).to include(main_teacher.id)
    expect(activity_json["users"].map { |u| u["id"] }).to include(student.id, inactive_student.id)
    expect(body.dig("activity_instance", "cover_teacher", "id")).to eq(cover_teacher.id)
    expect(body.dig("activity_instance", "teachers_activity_instances").map { |ti| ti["user_id"] })
      .to include(main_teacher.id)
    expect(body.dig("activity_instance", "student_attendances").map { |sa| sa["user"]["id"] }).to include(student.id)
    expect(body.dig("activity_instance", "inactive_students").map { |u| u["id"] })
      .to contain_exactly(inactive_student.id)
    # Plain integer ids (ActivityInstance#potential_covering_teachers ends in `.map(&:id)`) --
    # not User hashes, so there's nothing to field-scope here. See the file header comment.
    expect(body.dig("activity_instance", "potential_covering_teachers")).to include(potential_teacher.id)
    expect(activity_json["options"].first.dig("desired_activity", "activity_application", "user", "id"))
      .to eq(optional_student.id)
  end

  it "does not leak authentication_token or any other unsafe User field from any nested User node" do
    body = fetch_details
    activity_json = body.dig("activity_instance", "activity")

    safe_fields = TimeInterval::PLANNING_SAFE_USER_FIELDS.map(&:to_s)

    # Nodes scoped with a plain `only:` (no further `include:`) must carry exactly the safe fields.
    expect(activity_json["teacher"].keys).to match_array(safe_fields)
    expect(activity_json["teachers_activities"].first["teacher"].keys).to match_array(safe_fields)
    expect(body.dig("activity_instance", "cover_teacher").keys).to match_array(safe_fields)
    expect(body.dig("activity_instance", "teachers_activity_instances").first["teacher"].keys)
      .to match_array(safe_fields)
    expect(body.dig("activity_instance", "student_attendances").first["user"].keys).to match_array(safe_fields)
    expect(body.dig("activity_instance", "inactive_students").first.keys).to match_array(safe_fields)
    expect(
      activity_json["options"].first.dig("desired_activity", "activity_application", "user").keys
    ).to match_array(safe_fields)

    # `users` is scoped with `only:` plus further nested includes (levels, activity_refs,
    # teachers_activity_refs -- empty but still present; activity_application is omitted because
    # it resolved to nil for these fixtures), so it carries the safe fields plus those association
    # keys -- never authentication_token or any other raw column.
    expect(activity_json["users"].first.keys).to match_array(
      safe_fields + %w[levels activity_refs teachers_activity_refs]
    )

    # Belt-and-suspenders: nothing in the whole payload should ever carry the raw credential,
    # regardless of which node it would have come from.
    expect(response.body).not_to include("authentication_token")
  end
end

# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the (now fixed) KnownIssues.md entry: `planning_include_tree` used
# `methods: :inactive_students`, which serializes ActivityInstance#inactive_students' real `User`
# records with Rails' default as_json (every column, authentication_token included) instead of
# TimeInterval::PLANNING_SAFE_USER_FIELDS like every other nested User node in this tree. Fixed by
# moving it into the `include:` tree with the same `only:` scoping (app/models/time_interval.rb).
RSpec.describe "TimeInterval.planning_include_tree's inactive_students scoping" do
  let(:activity_ref_kind) { FactoryBot.create(:activity_ref_kind) }
  let(:activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind) }
  let(:location) { Location.create!(label: "Batiment inactive_students spec") }
  let(:room) { Room.create!(label: "Salle inactive_students spec", location: location) }

  let!(:lesson_interval) do
    TimeInterval.create!(start: 4.days.from_now.change(hour: 10), end: 4.days.from_now.change(hour: 11),
                         kind: "c", is_validated: true)
  end
  let!(:activity) do
    Activity.create!(time_interval: lesson_interval, activity_ref: activity_ref, room: room, location: location)
  end
  let!(:activity_instance) do
    ActivityInstance.create!(time_interval: lesson_interval, activity: activity, room: room, location: location)
  end

  let!(:inactive_student) do
    FactoryBot.create(:user, email: "inactive-student@example.com", first_name: "Inactive", last_name: "Student")
  end

  before do
    # `activity.users` (what ActivityInstance#inactive_students filters) is `has_many :users,
    # through: :students` -- a Student row is needed before the activity_applications/
    # desired_activities join below has anything to match against.
    Student.create!(user: inactive_student, activity: activity)

    # Makes `inactive_student` inactive for `lesson_interval`: an activity_application whose
    # begin_at is AFTER the lesson time, joined to this activity via a desired_activity -- see
    # ActivityInstance#inactive_students.
    application = ActivityApplication.create!(
      user: inactive_student,
      activity_application_status: ActivityApplicationStatus::ACTIVITY_ATTRIBUTED,
      begin_at: lesson_interval.start + 1.day
    )
    DesiredActivity.create!(activity_ref: activity_ref, activity_application: application, activity: activity)
  end

  # Spread the exact opts TimeInterval#as_json(include: planning_include_tree) would recurse
  # into activity_instance with -- not just the `include:` subtree -- so this matches production
  # whether inactive_students is modeled via `include:` (fixed) or `methods:` (pre-fix).
  def serialized_activity_instance
    activity_instance.as_json(**TimeInterval.planning_include_tree[:activity_instance])
  end

  it "includes the inactive student (sanity check the fixture reaches the feature under test)" do
    json = serialized_activity_instance

    expect(json["inactive_students"].map { |u| u["id"] }).to contain_exactly(inactive_student.id)
  end

  it "does not leak authentication_token or other unsafe User fields" do
    json = serialized_activity_instance

    expect(json["inactive_students"].first.keys).to match_array(
      TimeInterval::PLANNING_SAFE_USER_FIELDS.map(&:to_s)
    )
  end
end

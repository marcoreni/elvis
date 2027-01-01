# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Teacher access to assigned activity applications, by season" do
  let(:status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end
  let(:student) do
    FactoryBot.create(:user, email: "season-student@example.com", first_name: "Stu", last_name: "Dent",
                             birthday: "2010-01-01")
  end
  let(:teacher) do
    FactoryBot.create(:user, email: "season-teacher@example.com", is_teacher: true, first_name: "Tea",
                             last_name: "Cher", birthday: "1983-01-01")
  end
  let(:activity_ref) do
    FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
  end
  let(:previous_season) { create_season("previous", -2.years) }
  let(:current_season) { create_season("current", -6.months) }
  let(:apps_season) { create_season("next", 6.months) }

  before do
    Parameter.create!(label: "activity_applications.authorize_teachers", value: "true", value_type: "boolean")
    TeachersActivityRef.create!(user: teacher, activity_ref: activity_ref)
    allow(Season).to receive_messages(current: current_season, current_apps_season: apps_season)
  end

  def create_season(label, offset)
    start = Time.zone.now + offset
    Season.create!(
      label: label, start: start, end: start + 9.months,
      opening_date_for_applications: start - 3.months, opening_date_for_new_applications: start - 2.months,
      closing_date_for_applications: start + 1.month
    )
  end

  def application_for(season)
    application = ActivityApplication.create!(user: student, activity_application_status: status, season: season)
    application.add_activity(activity_ref.id)
    application
  end

  def teacher_access(application)
    ability = Ability.new(teacher)
    %i[read edit].map { |action| ability.can?(action, application) }
  end

  it "allows the current season and the applications season" do
    expect(teacher_access(application_for(current_season))).to eq([true, true])
    expect(teacher_access(application_for(apps_season))).to eq([true, true])
  end

  it "denies past seasons and applications without a season" do
    expect(teacher_access(application_for(previous_season))).to eq([false, false])
    expect(teacher_access(application_for(nil))).to eq([false, false])
  end

  it "denies everything when no season is current" do
    application = application_for(previous_season)
    allow(Season).to receive_messages(current: nil, current_apps_season: nil)

    expect(teacher_access(application)).to eq([false, false])
  end
end

# frozen_string_literal: true

require "rails_helper"

RSpec.describe ActivitiesApplicationsController, type: :controller do
  include Devise::Test::ControllerHelpers

  let(:status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end
  let(:student) do
    FactoryBot.create(:user, email: "siblings-student@example.com", first_name: "Stu", last_name: "Dent",
                             birthday: "2010-01-01")
  end
  let(:admin) do
    FactoryBot.create(:user, email: "siblings-admin@example.com", is_admin: true, first_name: "Adm",
                             last_name: "In", birthday: "1982-01-01")
  end
  let(:current_season) { create_season("current", -6.months) }
  let(:apps_season) { create_season("next", 6.months) }

  before do
    allow(Season).to receive_messages(current: current_season, current_apps_season: apps_season)
    sign_in admin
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
    ActivityApplication.create!(user: student, activity_application_status: status, season: season)
  end

  let(:previous_season) { create_season("previous", -2.years) }

  def loaded_ids(application)
    get :show, params: { id: application.id }

    controller.instance_variable_get(:@activity_application)["user"]["activity_applications"].pluck("id")
  end

  it "loads the student's applications of the opened season and the one before" do
    older = application_for(previous_season)
    opened = application_for(current_season)
    sibling = application_for(current_season)
    application_for(apps_season)

    expect(loaded_ids(opened)).to contain_exactly(older.id, opened.id, sibling.id)
  end

  context "when a teacher opens it" do
    let(:teacher) do
      FactoryBot.create(:user, email: "siblings-teacher@example.com", is_teacher: true, first_name: "Tea",
                               last_name: "Cher", birthday: "1983-01-01")
    end
    let(:activity_ref) do
      FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
    end

    before do
      Parameter.create!(label: "activity_applications.authorize_teachers", value: "true", value_type: "boolean")
      TeachersActivityRef.create!(user: teacher, activity_ref: activity_ref)
      sign_in teacher
    end

    def application_for(season)
      super.tap { |application| application.add_activity(activity_ref.id) }
    end

    it "includes the previous season only when the teacher has access to it" do
      older = application_for(previous_season)
      current = application_for(current_season)
      upcoming = application_for(apps_season)

      expect(loaded_ids(current)).to contain_exactly(current.id)
      expect(loaded_ids(upcoming)).to contain_exactly(current.id, upcoming.id)
      expect(loaded_ids(current)).not_to include(older.id)
    end
  end
end

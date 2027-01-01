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
    FactoryBot.create(:user, email: "list-student@example.com", first_name: "Stu", last_name: "Dent",
                             birthday: "2010-01-01")
  end
  let(:teacher) do
    FactoryBot.create(:user, email: "list-teacher@example.com", is_teacher: true, first_name: "Tea",
                             last_name: "Cher", birthday: "1983-01-01")
  end
  let(:activity_ref) do
    FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
  end
  let(:previous_season) { create_season("previous", -2.years) }
  let(:current_season) { create_season("current", -6.months) }
  let(:apps_season) { create_season("next", 6.months) }

  before do
    Parameter.create!(label: "activity_applications.authorize_teachers", value: authorized, value_type: "boolean")
    TeachersActivityRef.create!(user: teacher, activity_ref: activity_ref)
    allow(Season).to receive_messages(current: current_season, current_apps_season: apps_season)
    sign_in teacher
  end

  let(:authorized) { "true" }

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

  def request_list
    post :list, params: { filtered: [], page: 0, pageSize: 10 }, as: :json
  end

  def listed_ids
    response.parsed_body["applications"].pluck("id")
  end

  it "lists the current season and the applications season only" do
    expected = [application_for(current_season).id, application_for(apps_season).id]
    application_for(previous_season)

    request_list

    expect(listed_ids).to match_array(expected)
  end

  it "offers only those two seasons to filter on" do
    previous_season

    get :index

    expect(controller.instance_variable_get(:@seasons)).to eq([current_season, apps_season])
  end

  it "returns an empty list when no season is current" do
    application_for(previous_season)
    allow(Season).to receive_messages(current: nil, current_apps_season: nil)

    request_list

    expect(listed_ids).to eq([])
  end

  context "when teachers are not authorized" do
    let(:authorized) { "false" }

    it "refuses access instead of crashing" do
      application_for(current_season)

      request_list

      expect(response).to have_http_status(:forbidden)
    end
  end
end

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

  it "loads the student's other applications of the opened application's season" do
    opened = application_for(current_season)
    sibling = application_for(current_season)
    application_for(apps_season)

    get :show, params: { id: opened.id }

    loaded = controller.instance_variable_get(:@activity_application)["user"]["activity_applications"]
    expect(loaded.pluck("id")).to contain_exactly(opened.id, sibling.id)
  end
end

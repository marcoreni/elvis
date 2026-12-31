# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the comment-attribution bug logged in docs/KnownIssues.md:
# #create built the application comment with
# `Comment.new(user_id: params[:application][:user][:id], ...)`, trusting that
# client-supplied id unconditionally. Same root cause as the @user-resolution
# account-takeover bug fixed by PR #229 (see
# activities_applications_controller_myself_identity_spec.rb) -- here it lets a
# submitted comment be attributed to an arbitrary user id instead of the actual
# authenticated submitter.
#
# Fix: the comment is now always attributed to `current_user.id`.
RSpec.describe ActivitiesApplicationsController, type: :controller do
  include Devise::Test::ControllerHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:submitter) do
    FactoryBot.create(:user, email: "comment-author-submitter@example.com", first_name: "Sub",
                             last_name: "Mitter", birthday: "1980-01-01")
  end
  let(:other_user) do
    FactoryBot.create(:user, email: "comment-author-other@example.com", first_name: "Other",
                             last_name: "Person", birthday: "1990-01-01")
  end
  let(:activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind)) }
  let(:season) do
    Season.create!(
      label: "2025-2026",
      start: DateTime.new(2025, 9, 1), end: DateTime.new(2026, 6, 30),
      opening_date_for_applications: DateTime.new(2025, 7, 1),
      opening_date_for_new_applications: DateTime.new(2025, 8, 1),
      closing_date_for_applications: DateTime.new(2025, 10, 1),
      is_current: true
    )
  end

  # Same defensive re-find as the other activities_applications_controller specs: this
  # memoized constant can hold a since-rolled-back id depending on spec run order.
  let!(:treatment_pending_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end

  before { sign_in submitter }

  def create_with_comment(comment:, smuggled_user_id:)
    post :create, params: {
      application: {
        personSelection: "myself",
        comment: comment,
        user: { id: smuggled_user_id },
        infos: {
          id: submitter.id,
          birthday: "2000-06-15",
          sex: "M",
          handicap_description: "",
          checked_gdpr: true,
          checked_image_right: false,
          checked_newsletter: false,
          is_paying: true,
          identification_number: ""
        },
        season_id: season.id,
        intervals: [],
        selectedActivities: [activity_ref.id],
        practicedInstruments: [],
        selectedPacks: {},
        childhoodPreferences: {},
        levelQuestionnaireAnswers: {},
        applicationChangeAnswers: {}
      }
    }, as: :json
  end

  it "attributes the submitted comment to current_user, never to params[:application][:user][:id]" do
    create_with_comment(comment: "please call me back", smuggled_user_id: other_user.id)

    expect(response).to have_http_status(:ok)

    activity_application = ActivityApplication.where(user: submitter, season: season).last
    comment = activity_application.comments.last

    expect(comment).not_to be_nil
    expect(comment.content).to eq("please call me back")
    expect(comment.user_id).to eq(submitter.id)
    expect(comment.user_id).not_to eq(other_user.id)
  end
end

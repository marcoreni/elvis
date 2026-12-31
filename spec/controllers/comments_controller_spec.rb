# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the authorization gaps logged in docs/KnownIssues.md under
# "CommentsController#create lets the comment's author be spoofed too":
#
# 1. #create trusted a client-supplied `user_id` for the comment's author.
# 2. #create/#update trusted `commentable_id`/`commentable_type` with no check that
#    current_user has any relationship to the referenced record.
# 3. #update/#destroy had no ownership check at all -- any logged-in user could edit or
#    delete any comment.
RSpec.describe CommentsController, type: :controller do
  include Devise::Test::ControllerHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let!(:treatment_pending_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end
  let(:payment_schedule_status) { PaymentScheduleStatus.create!(label: "active") }

  let(:owner) do
    FactoryBot.create(:user, email: "comments-owner@example.com", first_name: "Own", last_name: "Er",
                             birthday: "1980-01-01")
  end
  let(:other_user) do
    FactoryBot.create(:user, email: "comments-other@example.com", first_name: "Oth", last_name: "Er",
                             birthday: "1981-01-01")
  end
  let(:admin) do
    FactoryBot.create(:user, email: "comments-admin@example.com", is_admin: true, first_name: "Adm",
                             last_name: "In", birthday: "1982-01-01")
  end
  let(:teacher) do
    FactoryBot.create(:user, email: "comments-teacher@example.com", is_teacher: true, first_name: "Tea",
                             last_name: "Cher", birthday: "1983-01-01")
  end

  let(:own_activity_application) do
    ActivityApplication.create!(user: owner, activity_application_status: treatment_pending_status)
  end
  let(:other_activity_application) do
    ActivityApplication.create!(user: other_user, activity_application_status: treatment_pending_status)
  end
  let(:own_payment_schedule) { PaymentSchedule.create!(user: owner, payment_schedule_status: payment_schedule_status) }
  let(:other_payment_schedule) do
    PaymentSchedule.create!(user: other_user, payment_schedule_status: payment_schedule_status)
  end

  describe "#create" do
    it "attributes the comment to current_user, never to a client-supplied user_id" do
      sign_in owner

      post :create, params: {
        comment: {
          commentable_type: "ActivityApplication", commentable_id: own_activity_application.id,
          user_id: other_user.id, content: "please call me back"
        }
      }, as: :json

      expect(response).to have_http_status(:ok)
      comment = Comment.last
      expect(comment.content).to eq("please call me back")
      expect(comment.user_id).to eq(owner.id)
      expect(comment.user_id).not_to eq(other_user.id)
    end

    it "rejects a commentable_type outside the allowlist of real commentable models" do
      sign_in owner

      post :create, params: {
        comment: { commentable_type: "User", commentable_id: other_user.id, content: "hi" }
      }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(Comment.count).to eq(0)
    end

    it "rejects an ActivityApplication the current_user has no relationship to" do
      sign_in owner

      post :create, params: {
        comment: {
          commentable_type: "ActivityApplication", commentable_id: other_activity_application.id,
          content: "hi"
        }
      }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(Comment.count).to eq(0)
    end

    it "allows commenting on an ActivityApplication the current_user owns" do
      sign_in owner

      post :create, params: {
        comment: {
          commentable_type: "ActivityApplication", commentable_id: own_activity_application.id,
          content: "hi"
        }
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Comment.count).to eq(1)
    end

    it "rejects a PaymentSchedule the current_user has no relationship to" do
      sign_in owner

      post :create, params: {
        comment: {
          commentable_type: "PaymentSchedule", commentable_id: other_payment_schedule.id,
          content: "hi"
        }
      }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(Comment.count).to eq(0)
    end

    it "allows commenting on a PaymentSchedule the current_user owns" do
      sign_in owner

      post :create, params: {
        comment: {
          commentable_type: "PaymentSchedule", commentable_id: own_payment_schedule.id,
          content: "hi"
        }
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Comment.count).to eq(1)
    end

    it "allows a teacher to comment on a TimeInterval that belongs to their own planning" do
      sign_in teacher
      planning = Planning.create!(user: teacher)
      availability = TimeInterval.create!(kind: "p")
      TimeSlot.create!(planning: planning, time_interval: availability)

      post :create, params: {
        comment: { commentable_type: "TimeInterval", commentable_id: availability.id, content: "hi" }
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Comment.count).to eq(1)
    end

    it "allows a family member to comment on a TimeInterval tied to their own activity application" do
      sign_in owner
      preference = TimeInterval.create!(kind: "o")
      DesiredTimeInterval.create!(activity_application: own_activity_application, time_interval: preference)

      post :create, params: {
        comment: { commentable_type: "TimeInterval", commentable_id: preference.id, content: "hi" }
      }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Comment.count).to eq(1)
    end

    it "rejects a TimeInterval the current_user has no relationship to" do
      sign_in owner
      unrelated = TimeInterval.create!(kind: "p")

      post :create, params: {
        comment: { commentable_type: "TimeInterval", commentable_id: unrelated.id, content: "hi" }
      }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(Comment.count).to eq(0)
    end

    # Regression: Abilities::ActivityApplicationAbilities.teacher_can_edit_assigned_for_current_season
    # only grants [:read, :edit] on an assigned (not owned) ActivityApplication, never :manage. An
    # earlier version of resolve_authorized_commentable! checked :manage unconditionally, so this
    # teacher got a 403 on every comment despite being allowed to review the application itself.
    context "with a teacher assigned to review an ActivityApplication they don't own" do
      let(:assigned_activity_ref) do
        FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
      end
      let(:season) do
        Season.create!(
          label: "current",
          start: 1.month.from_now, end: 10.months.from_now,
          opening_date_for_applications: 2.months.ago, opening_date_for_new_applications: 1.month.ago,
          closing_date_for_applications: 6.months.from_now, is_current: true
        )
      end
      let(:assigned_activity_application) do
        application = ActivityApplication.create!(
          user: other_user, activity_application_status: treatment_pending_status, season: season
        )
        application.add_activity(assigned_activity_ref.id)
        application
      end

      before do
        Rails.cache.delete("parameter_activity_applications.authorize_teachers")
        Parameter.create!(label: "activity_applications.authorize_teachers", value: "true",
                          value_type: "boolean")
        TeachersActivityRef.create!(user: teacher, activity_ref: assigned_activity_ref)
      end

      after { Rails.cache.delete("parameter_activity_applications.authorize_teachers") }

      it "allows the teacher to comment on the assigned application" do
        sign_in teacher

        post :create, params: {
          comment: {
            commentable_type: "ActivityApplication", commentable_id: assigned_activity_application.id,
            content: "reviewing this"
          }
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(Comment.count).to eq(1)
      end
    end
  end

  describe "#update" do
    let!(:comment) { Comment.create!(user: owner, commentable: own_activity_application, content: "original") }

    # Matches the real frontend payload (AvailabilityCommentModal.tsx, Summary.jsx,
    # PaymentsManagement.jsx all PATCH the full comment object, not a content-only diff).
    def update_params(content:)
      {
        id: comment.id,
        comment: {
          commentable_type: "ActivityApplication", commentable_id: own_activity_application.id,
          content: content
        }
      }
    end

    it "lets the comment's author update it" do
      sign_in owner

      patch :update, params: update_params(content: "edited"), as: :json

      expect(response).to have_http_status(:ok)
      expect(comment.reload.content).to eq("edited")
    end

    it "lets an admin update someone else's comment" do
      sign_in admin

      patch :update, params: update_params(content: "moderated"), as: :json

      expect(response).to have_http_status(:ok)
      expect(comment.reload.content).to eq("moderated")
    end

    it "rejects a different, non-owning, non-admin user" do
      sign_in other_user

      patch :update, params: update_params(content: "tampered"), as: :json

      expect(response).to have_http_status(:forbidden)
      expect(comment.reload.content).to eq("original")
    end

    # Same regression as the #create case above, but updating a comment the teacher
    # authored on the assigned (not owned) application.
    context "with a teacher assigned to review an ActivityApplication they don't own" do
      let(:assigned_activity_ref) do
        FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
      end
      let(:season) do
        Season.create!(
          label: "current",
          start: 1.month.from_now, end: 10.months.from_now,
          opening_date_for_applications: 2.months.ago, opening_date_for_new_applications: 1.month.ago,
          closing_date_for_applications: 6.months.from_now, is_current: true
        )
      end
      let(:assigned_activity_application) do
        application = ActivityApplication.create!(
          user: other_user, activity_application_status: treatment_pending_status, season: season
        )
        application.add_activity(assigned_activity_ref.id)
        application
      end
      let!(:teacher_comment) do
        Comment.create!(user: teacher, commentable: assigned_activity_application, content: "original")
      end

      before do
        Rails.cache.delete("parameter_activity_applications.authorize_teachers")
        Parameter.create!(label: "activity_applications.authorize_teachers", value: "true",
                          value_type: "boolean")
        TeachersActivityRef.create!(user: teacher, activity_ref: assigned_activity_ref)
      end

      after { Rails.cache.delete("parameter_activity_applications.authorize_teachers") }

      it "allows the teacher to update their comment on the assigned application" do
        sign_in teacher

        patch :update, params: {
          id: teacher_comment.id,
          comment: {
            commentable_type: "ActivityApplication", commentable_id: assigned_activity_application.id,
            content: "edited"
          }
        }, as: :json

        expect(response).to have_http_status(:ok)
        expect(teacher_comment.reload.content).to eq("edited")
      end
    end
  end

  describe "#destroy" do
    let!(:comment) { Comment.create!(user: owner, commentable: own_activity_application, content: "original") }

    it "lets the comment's author delete it" do
      sign_in owner

      delete :destroy, params: { id: comment.id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Comment.exists?(comment.id)).to be false
    end

    it "lets an admin delete someone else's comment" do
      sign_in admin

      delete :destroy, params: { id: comment.id }, as: :json

      expect(response).to have_http_status(:ok)
      expect(Comment.exists?(comment.id)).to be false
    end

    it "rejects a different, non-owning, non-admin user" do
      sign_in other_user

      delete :destroy, params: { id: comment.id }, as: :json

      expect(response).to have_http_status(:forbidden)
      expect(Comment.exists?(comment.id)).to be true
    end
  end
end

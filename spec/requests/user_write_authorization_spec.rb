# frozen_string_literal: true

require "rails_helper"

RSpec.describe "User write authorization", type: :request do
  include AuthorizationHelpers

  let!(:school) { School.first || School.create!(name: "École") }
  let!(:season) do
    Season.create!(label: "Saison users", start: 1.month.ago, end: 6.months.from_now,
                   opening_date_for_applications: 2.months.ago, opening_date_for_new_applications: 2.months.ago,
                   closing_date_for_applications: 2.months.from_now, is_current: true)
  end

  let!(:admin) { user("admin", is_admin: true) }
  let!(:outsider) { user("outsider") }
  let!(:payer) { user("payer") }
  let!(:teacher) { user("teacher", is_teacher: true) }
  let!(:child) { user("child") }
  let!(:family_link) do
    FamilyMemberUser.create!(user_id: payer.id, member_id: child.id, season: season, link: "père",
                             is_paying_for: false)
  end

  def refuses(*people, status: :forbidden)
    people.each { |who| expect_refused(who, status: status) }
  end

  describe "CSV user import" do
    def perform
      csv = Tempfile.new(["users", ".csv"])
      csv.write("first_name;last_name\n")
      csv.close
      post "/import_users", params: { csv_file: Rack::Test::UploadedFile.new(csv.path, "text/csv") },
                            headers: json_headers
    end

    admin_only("POST") do
      handler = instance_double(Users::CsvImportHandler, import_users: [])
      allow(Users::CsvImportHandler).to receive(:new).and_return(handler)
      perform_ok
      expect(handler).to have_received(:import_users)
    end

    it "never reaches the import handler for a non-admin" do
      expect(Users::CsvImportHandler).not_to receive(:new)
      refuses(outsider, teacher)
    end

    it "only shows the form to an admin" do
      sign_in outsider
      get "/import_users"
      expect(response).to redirect_to(root_url)

      sign_in admin
      get "/import_users"
      expect(response).to have_http_status(:ok)
    end
  end

  describe "DELETE /users/:id" do
    let!(:removable) { user("removable") }

    def perform = delete("/users/#{removable.id}", as: :json)

    # The action is broken (DestroyJob fails on `tmp` when dependencies are preselected): its
    # "class not found" answer shows the admin got through to the job.
    admin_only("destroy") do
      perform
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /users/createStudent" do
    def perform
      post "/users/createStudent", params: { user: { first_name: "New", last_name: "Student",
                                                     email: "new-student@example.com" } }, as: :json
    end

    admin_only("create_student") { expect { perform_ok }.to change(User, :count).by(1) }
  end

  describe "PUT /users/:id/attach" do
    def perform
      put "/users/#{outsider.id}/attach", params: { users: [{ id: admin.id, email: "taken@example.com" }] },
                                          as: :json
    end

    admin_only("attach_users") do
      perform
      expect(admin.reload.attached_to_id).to eq(outsider.id)
    end
  end

  describe "address links" do
    let!(:address) { Address.create!(street_address: "1 rue", postcode: "1", city: "Ville") }

    # Both actions are broken (User has no address=): reaching them is what matters.
    describe "PATCH /users/:id/change_address" do
      def perform = patch("/users/#{payer.id}/change_address", params: { new_address: address.id }, as: :json)

      admin_only("change_address") { expect { perform }.to raise_error(ActiveModel::UnknownAttributeError) }
    end

    describe "PATCH /users/:id/unlink_address" do
      def perform = patch("/users/#{payer.id}/unlink_address", as: :json)

      admin_only("unlink_address") { expect { perform }.to raise_error(ActiveModel::UnknownAttributeError) }
    end
  end

  describe "POST /users/:id/upload_avatar" do
    # The test environment configures no Active Storage service, so the attach itself is stubbed.
    let(:attached) { [] }

    before do
      calls = attached
      allow_any_instance_of(ActiveStorage::Attached::One).to receive(:attach) { |one, _| calls << one.record.id }
    end

    def upload(target)
      file = Rack::Test::UploadedFile.new(Rails.root.join("public/logo.png"), "image/png")
      post "/users/#{target.id}/upload_avatar", params: { avatar: file }, headers: json_headers
    end

    it "refuses unrelated users and teachers" do
      [outsider, teacher].each do |who|
        sign_in who
        upload(payer)

        expect(response).to have_http_status(:forbidden)
      end
      expect(attached).to be_empty
    end

    it "allows the user, their family and an admin" do
      [[payer, payer], [payer, child], [admin, outsider]].each do |who, target|
        sign_in who
        upload(target)

        expect(response).to be_successful
      end
      expect(attached).to eq([payer.id, child.id, outsider.id])
    end
  end

  describe "levels" do
    let!(:kind) { FactoryBot.create(:activity_ref_kind) }
    let!(:activity_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: kind) }
    let!(:other_ref) { FactoryBot.create(:activity_ref, activity_ref_kind: kind, label: "autre") }
    let!(:evaluation_level) { EvaluationLevelRef.create!(label: "Débutant", value: 1) }
    let!(:application) do
      status = ActivityApplicationStatus.first || ActivityApplicationStatus.create!(label: "En attente")
      ActivityApplication.create!(user: child, season: season, activity_application_status: status)
                         .tap do |a|
        DesiredActivity.create!(activity_application: a,
                                activity_ref: activity_ref)
      end
    end
    let(:assigned_teacher) { user("assigned", is_teacher: true).tap { |t| t.activity_refs << activity_ref } }

    def authorize_teachers
      Parameter.create!(label: "activity_applications.authorize_teachers", value: "true", value_type: "boolean")
    end

    def set_level(ref: activity_ref, season_id: season.id)
      post "/users/#{child.id}/levels", params: { season_id: season_id, activity_ref_id: ref.id,
                                                  evaluation_level_ref_id: evaluation_level.id }, as: :json
    end

    def delete_level
      delete "/users/#{child.id}/levels/#{season.id}/#{activity_ref.id}", as: :json
    end

    def expect_level_change_refused(who)
      sign_in who
      expect { set_level }.not_to change(Level, :count)
      expect(response).to have_http_status(:forbidden)

      level = child.levels.find_or_create_by!(season: season, activity_ref: activity_ref)
      expect { delete_level }.not_to change(Level, :count)
      expect(response).to have_http_status(:forbidden)
      level.destroy!
    end

    it "refuses the student, their family, unrelated users and unassigned teachers" do
      authorize_teachers
      [child, payer, outsider, teacher].each { |who| expect_level_change_refused(who) }
    end

    it "refuses an assigned teacher while teachers are not authorized" do
      expect_level_change_refused(assigned_teacher)
    end

    it "refuses an assigned teacher another activity, season or a list of ids" do
      authorize_teachers
      sign_in assigned_teacher

      expect { set_level(ref: other_ref) }.not_to change(Level, :count)
      expect(response).to have_http_status(:forbidden)

      expect { set_level(season_id: season.id + 1000) }.not_to change(Level, :count)
      expect(response).to have_http_status(:forbidden)

      post "/users/#{child.id}/levels", params: { season_id: season.id,
                                                  activity_ref_id: [activity_ref.id, other_ref.id] }, as: :json
      expect(response).to have_http_status(:forbidden)
    end

    it "allows an assigned teacher and an admin to set and delete" do
      authorize_teachers
      [assigned_teacher, admin].each do |who|
        sign_in who
        expect { set_level }.to change(Level, :count).by(1)
        expect { delete_level }.to change(Level, :count).by(-1)
      end
    end
  end

  describe "first-login account setup" do
    def save_account(target)
      patch "/save_new_account/#{target.id}", params: { user: { email: "setup-#{target.id}@example.com",
                                                                password: "Passw0rd!23",
                                                                password_confirmation: "Passw0rd!23" } }
    end

    it "refuses anyone else, including family" do
      [outsider, teacher, payer].each do |who|
        sign_in who
        expect { save_account(child) }.not_to(change { child.reload.encrypted_password })
        expect(response).to redirect_to(root_url)

        get "/create_account/#{child.id}"
        expect(response).to redirect_to(root_url)
      end
    end

    it "allows the account owner and an admin" do
      [child, admin].each do |who|
        sign_in who
        expect { save_account(child) }.to(change { child.reload.encrypted_password })
      end
    end
  end

  describe "POST /users/resend_confirmation" do
    let!(:pending_user) do
      user("pending").tap { |u| u.update_columns(encrypted_password: "", confirmation_token: "token") }
    end

    def resend(ids)
      post "/users/resend_confirmation", params: { ids: ids }, as: :json
    end

    it "refuses unrelated users and bulk sends by non-admins" do
      [[outsider, [pending_user.id]], [teacher, [pending_user.id]], [payer, []], [payer, nil],
       [payer, [child.id, pending_user.id]]].each do |who, ids|
        sign_in who
        resend(ids)

        expect(response).to have_http_status(:forbidden)
      end
      expect(enqueued_jobs.map { |job| job[:job] }).not_to include(ActionMailer::DeliveryJob)
    end

    it "allows the main account of an attached user and an admin" do
      pending_user.update_columns(attached_to_id: payer.id)

      [payer, admin].each do |who|
        sign_in who
        resend([pending_user.id])

        expect(response).to have_http_status(:ok)
      end
    end

    it "allows the user the account pays for" do
      FamilyMemberUser.create!(user_id: pending_user.id, member_id: payer.id, season: season, link: "enfant",
                               is_paying_for: true)
      sign_in payer
      resend([pending_user.id])

      expect(response).to have_http_status(:ok)
    end
  end

  describe "PATCH /users/:id" do
    def update_profile(target, **attributes)
      patch "/users/#{target.id}",
            params: { user: { first_name: target.first_name, last_name: target.last_name, levels: [],
                              **attributes } },
            as: :json
    end

    it "does not let a non-admin grant or revoke roles, on themselves or their family" do
      sign_in payer
      [payer, child].each do |target|
        update_profile(target, is_admin: true, is_teacher: true)

        expect(response).to have_http_status(:ok)
        expect(target.reload).to have_attributes(is_admin: false, is_teacher: false)
      end

      sign_in teacher
      expect { update_profile(teacher, is_teacher: false) }.not_to(change { teacher.reload.is_teacher })
    end

    it "lets an admin set roles" do
      sign_in admin

      expect { update_profile(child, is_teacher: true) }.to change { child.reload.is_teacher }.to(true)
    end

    it "does not update another user's level" do
      ref = FactoryBot.create(:activity_ref, activity_ref_kind: FactoryBot.create(:activity_ref_kind))
      foreign = outsider.levels.create!(season: season, activity_ref: ref)
      level = EvaluationLevelRef.create!(label: "Expert", value: 9)

      sign_in payer
      expect do
        update_profile(payer, levels: [{ id: foreign.id, isUpdated: true, evaluation_level_ref_id: level.id }])
      end.to raise_error(ActiveRecord::RecordNotFound)
      expect(foreign.reload.evaluation_level_ref_id).to be_nil
    end
  end

  describe "GET /new_application/:id" do
    it "refuses an unrelated user before creating anything" do
      sign_in outsider

      expect { get "/new_application/#{payer.id}" }.not_to change(PreApplication, :count)
      expect(response).to redirect_to(root_url)
    end
  end
end

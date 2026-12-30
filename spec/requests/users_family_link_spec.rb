# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md's "A newly-added family link can show 'No family
# link' instead of the edit form" (Manual QA pass 2026-12-07). The suspected root cause (a
# user_id/member_id direction mismatch between
# FamilyMemberUsers.add_family_member_with_confirmation
# and User#family_link_with) did not reproduce after investigation -- see the updated KnownIssues
# entry -- but these flows are exactly the ones that were suspect, so they're kept as regression
# coverage. Exercises PUT /users/:id/update_family with a payload shaped exactly like
# frontend/components/userForm/HandleFamilyMember.jsx's onSubmit (a single-element `user.family`
# array, `is_inverse: true` by default since no existing `familyMember` is passed when adding --
# see HandleFamilyMember.jsx's `formattedInitialValues`), then GET /users/:id?tab=family and checks
# whether the newly-linked member's row renders the edit-link form (`family_link_heading`) or the
# "No family link" fallback (`no_family_link_heading`).
RSpec.describe "Users family links", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:admin) { FactoryBot.create(:user, email: "family-link-admin@example.com", is_admin: true) }
  let(:parent) do
    FactoryBot.create(:user, email: "family-link-parent@example.com", first_name: "Parent", last_name: "Dupont")
  end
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

  before { sign_in admin }

  # Mirrors HandleFamilyMember.jsx's onSubmit payload for the "add" flow: no `familyMember` prop,
  # so `initial_is_inverse` is nil and `is_inverse` defaults to true.
  def add_family_member_payload(user:, attach_to_user:, member_overrides: {})
    {
      user: user.as_json.merge(
        "family" => [
          {
            id: nil,
            first_name: "Child",
            last_name: "Dupont",
            email: attach_to_user ? nil : "family-link-child@example.com",
            birthday: "2015-01-01",
            link: "enfant",
            is_inverse: true,
            is_attached: attach_to_user,
            attach_to_user: attach_to_user,
            initial_is_inverse: nil,
            telephones: [],
            addresses: [],
            is_accompanying: false,
            is_paying_for: false,
            is_legal_referent: false,
            is_to_call: false
          }.merge(member_overrides)
        ]
      ),
      has_mdp: true
    }
  end

  # Isolates the <div class="contact-thumb"> block for a given first name, via its <h3> (see
  # app/views/users/_family.html.erb), so we don't accidentally match the admin's own "add"
  # button/heading elsewhere on the page. Real DOM traversal (same approach as
  # spec/requests/navigation_menu_active_section_spec.rb's section_li) rather than a tag-counting
  # regex, which would only coincidentally land on the right boundary.
  def contact_block_for(body, first_name)
    doc = Nokogiri::HTML(body)
    heading = doc.css(".contact-thumb h3").find { |h3| h3.text.include?(first_name) }
    heading&.ancestors(".contact-thumb")&.first
  end

  shared_examples "the new family member shows the edit-link form, not the no-family-link fallback" do
    it "creates a FamilyMemberUser row for the new member and the season" do
      expect { subject }.to change(FamilyMemberUser.unscoped, :count).by(1)

      row = FamilyMemberUser.unscoped.order(:id).last
      expect(row.season_id).to eq(season.id)
      expect([row.user_id, row.member_id]).to include(parent.id)
    end

    it "renders the family tab with the edit-link form for the new member, not 'No family link'" do
      subject

      get "/users/#{parent.id}", params: { tab: "family" }
      expect(response).to have_http_status(:ok)

      child = User.find_by!(first_name: "Child", last_name: "Dupont")
      child_block = contact_block_for(response.body, child.first_name)
      expect(child_block).not_to be_nil, "expected to find the new child's row in the rendered family tab"

      expect(child_block.text).to include("Lien Familial")
      expect(child_block.text).not_to include("Pas de lien familial")
    end
  end

  describe "adding a brand-new, non-attached family member" do
    subject do
      put "/users/#{parent.id}/update_family",
          params: add_family_member_payload(user: parent, attach_to_user: false), as: :json
    end

    include_examples "the new family member shows the edit-link form, not the no-family-link fallback"
  end

  describe "adding a brand-new family member attached to the profile (no email, attach_to_user: true)" do
    subject do
      put "/users/#{parent.id}/update_family",
          params: add_family_member_payload(user: parent, attach_to_user: true), as: :json
    end

    include_examples "the new family member shows the edit-link form, not the no-family-link fallback"
  end

  describe "linking a pre-existing user with the default (is_inverse: true) payload" do
    let!(:existing_member) do
      FactoryBot.create(
        :user, email: "family-link-existing@example.com", first_name: "Existing", last_name: "Membre"
      )
    end

    subject do
      put "/users/#{parent.id}/update_family",
          params: add_family_member_payload(
            user: parent, attach_to_user: false,
            member_overrides: {
              id: existing_member.id,
              first_name: existing_member.first_name,
              last_name: existing_member.last_name,
              email: existing_member.email,
              link: "père"
            }
          ),
          as: :json
    end

    it "creates a FamilyMemberUser row linking the two existing users" do
      expect { subject }.to change(FamilyMemberUser.unscoped, :count).by(1)

      row = FamilyMemberUser.unscoped.order(:id).last
      expect(row.season_id).to eq(season.id)
      expect([row.user_id, row.member_id]).to contain_exactly(parent.id, existing_member.id)
    end

    it "renders the family tab with the edit-link form for the existing member" do
      subject

      get "/users/#{parent.id}", params: { tab: "family" }
      expect(response).to have_http_status(:ok)

      child_block = contact_block_for(response.body, existing_member.first_name)
      expect(child_block).not_to be_nil, "expected to find the existing member's row in the rendered family tab"

      expect(child_block.text).to include("Lien Familial")
      expect(child_block.text).not_to include("Pas de lien familial")
    end
  end

  # Regression coverage: update_family required login (ApplicationController's authenticate_user!
  # isn't skipped for this action) but had no authorize!/can? check at all -- any authenticated
  # user could add a family member to ANY user id, not just their own profile or a family member
  # they already manage. Ability#initialize defines `can :manage, User, id: family_ids` (family_ids
  # = the user's own id + their existing family's ids + attached accounts), the same ability
  # UsersController#update_activities already authorizes against (`authorize! :update, user`), so
  # UsersController#update_family now does the same.
  describe "authorization: update_family is scoped to the caller's own profile/family" do
    let(:unrelated_user) do
      FactoryBot.create(
        :user, email: "family-link-unrelated@example.com", first_name: "Unrelated", last_name: "Stranger"
      )
    end

    before { sign_in unrelated_user }

    it "rejects a logged-in user calling update_family on an arbitrary, unrelated user's id" do
      expect do
        put "/users/#{parent.id}/update_family",
            params: add_family_member_payload(user: parent, attach_to_user: false), as: :json
      end.not_to change(FamilyMemberUser.unscoped, :count)

      expect(response).to have_http_status(:forbidden)
    end

    it "still allows the user to call update_family on their own profile" do
      put "/users/#{unrelated_user.id}/update_family",
          params: add_family_member_payload(user: unrelated_user, attach_to_user: false), as: :json

      expect(response).to have_http_status(:created)
    end
  end

  # Account-takeover regression: the path-level authorize! above only checks that the caller may
  # manage the PATH user (their own profile). It does nothing to the NESTED member[:id] values
  # inside params[:user][:family], which FamilyMemberUsers.add_family_member_with_confirmation
  # (app/services/family_member_users.rb) passed straight to `User.find(member[:id])` with no
  # ownership check at all, then overwrote with attacker-controlled email/first_name/last_name/
  # birthday/identification_number and saved -- silently, since the confirmation email is only
  # sent when member[:id] is nil (an actually-new member). An authenticated attacker calling
  # update_family on THEIR OWN id, with family: [{ id: <victim's real id>, email:
  # "attacker@evil.example" }], could take over any account this way (reset the password against
  # the email they just set). See docs/KnownIssues.md.
  describe "authorization: nested family[].id must already be linked to the caller (or admin)" do
    let(:attacker) do
      FactoryBot.create(
        :user, email: "family-link-attacker@example.com", first_name: "Attacker", last_name: "Evil"
      )
    end
    let(:victim) do
      FactoryBot.create(
        :user, email: "family-link-victim@example.com", first_name: "Victim", last_name: "Real",
               birthday: "1990-01-01"
      )
    end

    before { sign_in attacker }

    it "rejects a nested family[].id pointing at a real, unrelated user and leaves them untouched" do
      victim_original_attributes = victim.reload.attributes

      expect do
        put "/users/#{attacker.id}/update_family",
            params: add_family_member_payload(
              user: attacker, attach_to_user: false,
              member_overrides: {
                id: victim.id,
                email: "attacker-controlled@evil.example",
                first_name: "Pwned",
                last_name: "Account",
                birthday: "2000-01-01"
              }
            ),
            as: :json
      end.not_to change(FamilyMemberUser.unscoped, :count)

      expect(response).to have_http_status(:forbidden)

      victim.reload
      expect(victim.email).to eq(victim_original_attributes["email"])
      expect(victim.first_name).to eq(victim_original_attributes["first_name"])
      expect(victim.last_name).to eq(victim_original_attributes["last_name"])
      expect(victim.birthday.to_s).to eq(victim_original_attributes["birthday"].to_s)
    end

    it "still allows linking a real, pre-existing user as a family member when the caller is an admin" do
      sign_in admin

      put "/users/#{parent.id}/update_family",
          params: add_family_member_payload(
            user: parent, attach_to_user: false,
            member_overrides: {
              id: victim.id,
              first_name: victim.first_name,
              last_name: victim.last_name,
              email: victim.email,
              link: "père"
            }
          ),
          as: :json

      expect(response).to have_http_status(:created)
      linked = FamilyMemberUser.unscoped.where(season_id: season.id).any? do |fmu|
        [fmu.user_id, fmu.member_id].sort == [parent.id, victim.id].sort
      end
      expect(linked).to be true
    end

    # FamilyMemberUsers.validate_member_ids! called `member[:id].to_i` unguarded; a non-scalar
    # id (a Hash/Array from crafted JSON) isn't blank, so it skipped the blank-guard and raised
    # NoMethodError (uncaught 500) instead of being rejected as invalid.
    it "rejects a malformed, non-scalar nested family[].id with a 403 instead of crashing" do
      expect do
        put "/users/#{attacker.id}/update_family",
            params: add_family_member_payload(
              user: attacker, attach_to_user: false,
              member_overrides: { id: { "malicious" => "payload" } }
            ),
            as: :json
      end.not_to change(FamilyMemberUser.unscoped, :count)

      expect(response).to have_http_status(:forbidden)
    end

    # Bug: `validate_member_ids!`'s `current_user&.admin?` bypass returned before the malformed-id
    # format check ran at all, so an ADMIN caller sending the exact same non-scalar id skipped
    # validation entirely and fell through to `User.find(member[:id])` in
    # add_family_member_with_confirmation's own loop, raising instead of getting the same clean
    # rejection a non-admin gets above.
    it "rejects a malformed, non-scalar nested family[].id from an admin caller too, instead of raising" do
      sign_in admin

      expect do
        put "/users/#{parent.id}/update_family",
            params: add_family_member_payload(
              user: parent, attach_to_user: false,
              member_overrides: { id: { "malicious" => "payload" } }
            ),
            as: :json
      end.not_to change(FamilyMemberUser.unscoped, :count)

      expect(response).to have_http_status(:forbidden)
    end

    # Bug: an empty-string member[:id] passed validate_member_ids!'s blank-guard (`"".blank?` is
    # true, same as nil -- correctly treated as "no id provided"), but the main loop in
    # add_family_member_with_confirmation used `if member[:id]`, where "" is truthy, so it called
    # User.find("") and raised ActiveRecord::RecordNotFound uncaught instead of creating a new
    # member the way a real nil id does.
    it "treats an empty-string nested family[].id like a missing id instead of crashing" do
      expect do
        put "/users/#{attacker.id}/update_family",
            params: add_family_member_payload(
              user: attacker, attach_to_user: false,
              member_overrides: { id: "" }
            ),
            as: :json
      end.to change(FamilyMemberUser.unscoped, :count).by(1)

      expect(response).to have_http_status(:created)
    end

    # Bug: validate_member_ids! only accepted Integer/String ids, rejecting a Float (which is what
    # a JSON number with a decimal point, e.g. 5.0, parses to in Ruby) even when it represents a
    # real, already-linked family member.
    describe "a Float-typed nested family[].id for an already-linked member" do
      let(:linked_member) do
        FactoryBot.create(
          :user, email: "family-link-float@example.com", first_name: "Linked", last_name: "Float"
        )
      end

      before do
        FamilyMemberUser.create!(user: attacker, member: linked_member, season: season, link: "enfant")
        sign_in attacker
      end

      it "accepts it instead of rejecting it as malformed" do
        put "/users/#{attacker.id}/update_family",
            params: add_family_member_payload(
              user: attacker, attach_to_user: false,
              member_overrides: {
                id: linked_member.id.to_f,
                first_name: linked_member.first_name,
                last_name: linked_member.last_name,
                email: linked_member.email,
                link: "enfant"
              }
            ),
            as: :json

        expect(response).to have_http_status(:created)
      end
    end
  end
end

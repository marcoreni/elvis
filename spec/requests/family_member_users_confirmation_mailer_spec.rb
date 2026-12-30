# frozen_string_literal: true

require "rails_helper"

# Regression coverage mirroring spec/controllers/registrations_mailer_class_spec.rb: that PR fixed
# RegistrationsController#create calling Devise::Mailer directly instead of the app's own
# DeviseMailer subclass, but missed an identical call site in
# FamilyMemberUsers.add_family_member_with_confirmation (exercised here via
# PUT /users/:id/update_family, see UsersController#update_family), which sends a confirmation
# email for a brand-new, non-attached family member the same way.
RSpec.describe "Family member confirmation mailer", type: :request do
  include Devise::Test::IntegrationHelpers

  around do |example|
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
    example.run
    Rails.cache.delete("current_season")
    Rails.cache.delete("current_apps_season")
  end

  let(:admin) { FactoryBot.create(:user, email: "family-mailer-admin@example.com", is_admin: true) }
  let(:parent) do
    FactoryBot.create(:user, email: "family-mailer-parent@example.com", first_name: "Parent", last_name: "Dupont")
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

  # DeviseMailer#confirmation_instructions reads School.first.name for the mail subject, and
  # needs a non-blank "from" to deliver at all (the real-world default_from Parameter, seeded by
  # db/seeds.rb in every deployed environment).
  let!(:school) { School.create!(name: "École de Test") }
  let!(:default_from_parameter) do
    Parameter.create!(
      label: "app.application_mailer.default_from",
      value_type: "string",
      value: "no-reply@family-mailer-spec.example.com"
    )
  end

  before { sign_in admin }

  def add_family_member_payload
    {
      user: parent.as_json.merge(
        "family" => [
          {
            id: nil,
            first_name: "Child",
            last_name: "Dupont",
            email: "family-mailer-child@example.com",
            birthday: "2015-01-01",
            link: "enfant",
            is_inverse: true,
            is_attached: false,
            attach_to_user: false,
            initial_is_inverse: nil,
            telephones: [],
            addresses: [],
            is_accompanying: false,
            is_paying_for: false,
            is_legal_referent: false,
            is_to_call: false
          }
        ]
      ),
      has_mdp: true
    }
  end

  subject(:add_family_member) do
    put "/users/#{parent.id}/update_family", params: add_family_member_payload, as: :json
  end

  it "sends the new family member's confirmation email through DeviseMailer, not Devise::Mailer" do
    expect(Devise::Mailer).not_to receive(:confirmation_instructions)
    expect(DeviseMailer).to receive(:confirmation_instructions).and_call_original

    add_family_member

    expect(response).to have_http_status(:created)
  end

  it "delivers the confirmation email with the app-configured from address" do
    add_family_member

    expect(response).to have_http_status(:created)
    mail = ActionMailer::Base.deliveries.last
    expect(mail.from).to eq(["no-reply@family-mailer-spec.example.com"])
  end
end

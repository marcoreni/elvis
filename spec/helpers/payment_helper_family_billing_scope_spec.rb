# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md "PaymentHelper.generate_payer_payment_summary_data's
# per-activity loop only bills the payer, not the whole family, for non-formula activities".
#
# `students` is built by flattening `get_list_of_activities` across the whole family (payer +
# every member returned by `whole_family`), but the per-activity `desired` lookup filtered on the
# method's fixed `user` (the payer) instead of the activity's own owner -- so a family member
# other than the payer always failed to match (`da.activity_application.user_id` is the family
# member's id, never the payer's), and their own non-formula desired activity was silently
# dropped from the payer's bill. The formula-grouping code added by PR #223 right below this loop
# does not have this bug -- it matches each desired activity's own `activity_application.user_id`.
RSpec.describe PaymentHelper do
  let(:location) { Location.create!(label: "Batiment payment helper family billing spec") }
  let(:room) { Room.create!(label: "Salle payment helper family billing spec", location: location) }
  let(:activity_ref_kind) { FactoryBot.create(:activity_ref_kind) }
  let(:payer_activity_ref) do
    FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind, label: "Guitare")
  end
  let(:sibling_activity_ref) do
    FactoryBot.create(:activity_ref, activity_ref_kind: activity_ref_kind, label: "Violoncelle")
  end

  let(:season) do
    Season.create!(
      label: "Saison payment helper family billing spec",
      start: 3.days.from_now.beginning_of_day,
      end: 10.days.from_now.end_of_day,
      opening_date_for_applications: 30.days.ago,
      opening_date_for_new_applications: 25.days.ago,
      closing_date_for_applications: 1.day.ago
    )
  end

  let(:time_interval) do
    start_time = (season.start + 1.day).change(hour: 10, min: 0)
    TimeInterval.create!(start: start_time, end: start_time + 1.hour, kind: "c", is_validated: true)
  end

  let(:payer_activity) do
    Activity.create!(time_interval: time_interval, activity_ref: payer_activity_ref, room: room, location: location)
  end
  let(:sibling_activity) do
    Activity.create!(time_interval: time_interval, activity_ref: sibling_activity_ref, room: room,
                     location: location)
  end

  let(:pricing_category) { PricingCategory.create!(name: "Tarif payment helper family billing spec", is_a_pack: false) }

  let!(:payer_activity_ref_pricing) do
    ActivityRefPricing.create!(
      activity_ref: payer_activity_ref, price: 200.0, pricing_category: pricing_category, from_season: season
    )
  end
  let!(:sibling_activity_ref_pricing) do
    ActivityRefPricing.create!(
      activity_ref: sibling_activity_ref, price: 350.0, pricing_category: pricing_category, from_season: season
    )
  end

  let(:payer) do
    FactoryBot.create(:user, email: "payment-helper-family-billing-payer@example.com",
                             first_name: "Payer", last_name: "PaymentHelperFamilyBillingSpec")
  end
  let(:sibling) do
    FactoryBot.create(:user, email: "payment-helper-family-billing-sibling@example.com",
                             first_name: "Sibling", last_name: "PaymentHelperFamilyBillingSpec")
  end

  let!(:family_link) do
    FamilyMemberUser.create!(user: payer, member: sibling, season: season, link: "frère", is_paying_for: false)
  end

  let!(:activity_application_status) do
    ActivityApplicationStatus.find_or_create_by!(
      id: ActivityApplicationStatus::TREATMENT_PENDING_ID,
      label: "En attente de traitement", is_stopping: false, is_active: true
    )
  end

  let!(:payer_activity_application) do
    ActivityApplication.create!(
      user: payer, season: season, activity_application_status: activity_application_status
    )
  end
  let!(:payer_desired_activity) do
    DesiredActivity.create!(
      activity_ref: payer_activity_ref,
      activity_application: payer_activity_application,
      pricing_category: pricing_category,
      activity: payer_activity,
      is_validated: true
    )
  end
  let!(:payer_student) { Student.create!(user: payer, activity: payer_activity) }

  let!(:sibling_activity_application) do
    ActivityApplication.create!(
      user: sibling, season: season, activity_application_status: activity_application_status
    )
  end
  let!(:sibling_desired_activity) do
    DesiredActivity.create!(
      activity_ref: sibling_activity_ref,
      activity_application: sibling_activity_application,
      pricing_category: pricing_category,
      activity: sibling_activity,
      is_validated: true
    )
  end
  let!(:sibling_student) { Student.create!(user: sibling, activity: sibling_activity) }

  describe ".generate_payer_payment_summary_data" do
    it "bills both the payer's and the family member's own non-formula activity, not just the payer's" do
      data = nil

      I18n.with_locale(:fr) do
        data = described_class.generate_payer_payment_summary_data(payer, season)
      end

      des_rows = data.select { |d| d[:type] == :des }
      by_id = des_rows.index_by { |d| d[:id] }

      expect(by_id[payer_desired_activity.id]).not_to be_nil
      expect(by_id[payer_desired_activity.id][:amount]).to eq(200.0)

      expect(by_id[sibling_desired_activity.id]).not_to be_nil,
                                                        "expected the sibling's own non-formula desired " \
                                                        "activity to appear in the payer's bill, not be " \
                                                        "silently dropped"
      expect(by_id[sibling_desired_activity.id][:amount]).to eq(350.0)
      expect(by_id[sibling_desired_activity.id][:user_full_name]).to eq(sibling.full_name)

      expect(des_rows.size).to eq(2)
    end

    context "when the sibling's own activity is formula-enrolled and the payer's is not" do
      let!(:formule) do
        f = Formule.new(name: "Formule mixte", number_of_items: 1)
        f.formule_items.build(item: sibling_activity_ref)
        f.save!
        f
      end

      let!(:formule_pricing) do
        FormulePricing.create!(formule: formule, pricing_category: pricing_category, from_season: season,
                               price: 275.0)
      end

      let!(:sibling_activity_application) do
        ActivityApplication.create!(
          user: sibling, season: season, activity_application_status: activity_application_status,
          formule_id: formule.id
        )
      end

      it "bills the payer's activity individually and the sibling's as a formula row, without double-billing" do
        data = nil

        I18n.with_locale(:fr) do
          data = described_class.generate_payer_payment_summary_data(payer, season)
        end

        des_rows = data.select { |d| d[:type] == :des }
        expect(des_rows.size).to eq(2)

        individual_row = des_rows.find { |d| d[:id] == payer_desired_activity.id }
        expect(individual_row).not_to be_nil
        expect(individual_row[:amount]).to eq(200.0)
        expect(individual_row[:isFormula]).to be_falsey

        formula_row = des_rows.find { |d| d[:isFormula] }
        expect(formula_row).not_to be_nil
        expect(formula_row[:amount]).to eq(275.0)
        expect(formula_row[:formula_activities]).to eq([sibling_desired_activity.id])
        expect(formula_row[:user_full_name]).to eq(sibling.full_name)

        # The sibling's formula-enrolled activity must not also be billed through the
        # individual/non-formula path.
        expect(des_rows.any? { |d| d[:id] == sibling_desired_activity.id }).to be(false)
      end
    end
  end

  describe "SyncDuePaymentWithPayerTermsJob" do
    let(:payment_schedule_status) { PaymentScheduleStatus.create!(label: "En attente de règlement") }

    let!(:payment_schedule) do
      PaymentSchedule.create!(
        user: payer, payable_type: "User", season: season, payment_schedule_status: payment_schedule_status
      )
    end

    let(:payment_schedule_options) do
      PaymentScheduleOptions.create!(
        label: "Mensuel", payments_months: [0, 1, 2], available_payments_days: [5, 10, 15],
        pricing_category: pricing_category
      )
    end

    let!(:payer_payment_terms) do
      PayerPaymentTerms.create!(
        payer: payer, season: season, payment_schedule_options: payment_schedule_options, day_for_collection: 0
      )
    end

    it "bills the full family total (payer's + sibling's activity), not just the payer's" do
      expect do
        SyncDuePaymentWithPayerTermsJob.perform_now(creation: true, id: payer_payment_terms.id)
      end.to change { payment_schedule.due_payments.count }.from(0).to(3)

      total_billed = payment_schedule.due_payments.sum(:amount)
      expect(total_billed).to be_within(0.01).of(550.0)
      expect(total_billed).not_to be_within(0.01).of(200.0)
    end
  end
end

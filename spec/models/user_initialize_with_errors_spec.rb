# frozen_string_literal: true

require "rails_helper"

# Regression coverage for docs/KnownIssues.md "Hardcoded French error strings bypass I18n in
# several controllers" (logged in PR #178, fixed here): User.initialize_with_errors hardcoded its
# message in French via errors.add(:base, "<french sentence>"). Fixed by switching to a symbol
# key (errors.add(:base, :account_not_found)), resolved through
# activerecord.errors.models.user.attributes.base.account_not_found -- the same convention
# already used by the sibling duplicate_email/duplicate_identity keys in config/locales/*.yml.
RSpec.describe User do
  describe ".initialize_with_errors" do
    %w[fr en].each do |lng|
      it "adds the #{lng} account_not_found message to errors[:base]" do
        # ActiveModel::Errors#full_messages/#[] resolves the message lazily against the
        # *current* I18n.locale at read time, not at #add time -- same as in production, where
        # the read happens inside the request's own I18n.with_locale (ApplicationController
        # #switch_locale), so both the add and the read must share one locale scope here too.
        I18n.with_locale(lng) do
          record = User.initialize_with_errors({})

          expect(record.errors[:base])
            .to eq([I18n.t("activerecord.errors.models.user.attributes.base.account_not_found", locale: lng)])
        end
      end
    end

    it "has genuinely distinct fr/en copy (catches a copy-paste locale bug)" do
      fr_msg = I18n.t("activerecord.errors.models.user.attributes.base.account_not_found", locale: "fr")
      en_msg = I18n.t("activerecord.errors.models.user.attributes.base.account_not_found", locale: "en")
      expect(fr_msg).not_to eq(en_msg)
    end
  end
end

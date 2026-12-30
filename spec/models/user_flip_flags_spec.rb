# frozen_string_literal: true

require "rails_helper"

# Regression coverage for the `User#flip_flags` unconditional-`before_save` bug (see
# docs/KnownIssues.md before this fix landed, and app/models/user.rb's `before_save :flip_flags`
# wiring). `flip_flags` always forced `first_connection = false, has_verified_infos = true` on
# every save, including the very first one, silently undoing whatever a creation path had just
# assigned (e.g. RegistrationsController#create's admin/parent-created-user branch).
RSpec.describe User, type: :model do
  def unsaved_user(overrides = {})
    suffix = SecureRandom.hex(4)
    FactoryBot.build(
      :user,
      email: "flip-flags-#{suffix}@example.com",
      first_name: "Flip#{suffix}",
      last_name: "Flags#{suffix}",
      **overrides
    )
  end

  describe "#flip_flags" do
    it "persists the admin/parent-created-user flow's own first_connection: true, " \
       "has_verified_infos: false on creation" do
      user = unsaved_user(first_connection: true, has_verified_infos: false)

      user.save!

      expect(user.reload.first_connection).to be true
      expect(user.has_verified_infos).to be false
    end

    it "still persists normal signup's own first_connection: false, has_verified_infos: true " \
       "pairing on creation" do
      user = unsaved_user(first_connection: false, has_verified_infos: true)

      user.save!

      expect(user.reload.first_connection).to be false
      expect(user.has_verified_infos).to be true
    end

    it "flips an existing user's flags on a later save, so an admin/parent-created user whose " \
       "first_connection is left at true doesn't stay that way forever -- this is also what " \
       "makes Devise's trackable sign-in update (an ordinary save) act as the real " \
       "'first connection' event" do
      user = unsaved_user(first_connection: true, has_verified_infos: false)
      user.save!

      user.update!(first_name: "Changed")

      expect(user.reload.first_connection).to be false
      expect(user.has_verified_infos).to be true
    end
  end
end

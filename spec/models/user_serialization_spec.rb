# frozen_string_literal: true

require "rails_helper"

RSpec.describe User, "serialization" do
  let(:user) do
    FactoryBot.create(:user, email: "serialize@example.com", first_name: "Se", last_name: "Rial",
                             birthday: "1980-01-01")
  end

  it "never includes the authentication token, directly or nested" do
    expect(user.authentication_token).to be_present

    expect(user.as_json).not_to have_key("authentication_token")
    expect(user.as_json(except: %i[email])).not_to include("authentication_token", "email")
    expect(user.as_json(include: { telephones: {} })).not_to have_key("authentication_token")
    expect(user.as_json(only: %i[id authentication_token])).to eq("id" => user.id)
    expect(user.to_json).not_to include(user.authentication_token)
    expect(Comment.new(user: user).to_json(include: :user)).not_to include(user.authentication_token)
  end
end

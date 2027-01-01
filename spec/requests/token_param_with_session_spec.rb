# frozen_string_literal: true

require "rails_helper"

RSpec.describe "auth_token parameter on a signed-in request", type: :request do
  include Devise::Test::IntegrationHelpers

  def make_user(name)
    FactoryBot.create(:user, email: "#{name}@example.com", first_name: name, last_name: "Token",
                             birthday: "1980-01-01")
  end

  # The frontend can stop sending ?auth_token= : the session already decides who is signed in.
  it "is ignored in favour of the session" do
    signed_in = make_user("session")
    other = make_user("other")
    sign_in signed_in

    get "/", params: { auth_token: other.authentication_token }

    expect(controller.current_user).to eq(signed_in)
  end

  it "does not sign anyone in when the token is missing" do
    make_user("untokened").update_columns(authentication_token: nil)

    get "/u/sign_in_with_token"

    expect(controller.current_user).to be_nil
  end
end

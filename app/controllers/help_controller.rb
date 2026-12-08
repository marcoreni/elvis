# frozen_string_literal: true

class HelpController < ApplicationController
  skip_before_action :authenticate_user!
  before_action :set_current_user

  def index
    @help = HelpCenter.content(I18n.locale)

    render :index, layout: "simple" if @current_user.nil?
  end
end

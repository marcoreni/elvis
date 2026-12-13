# frozen_string_literal: true

class AutosuggestController < ApplicationController
  def cities
    cities = User.select(:city)
                 .map(&:city)
                 .compact
                 .map(&:titlecase)
                 .uniq
                 .map { |c| { name: c } }
    render json: cities
  end
end

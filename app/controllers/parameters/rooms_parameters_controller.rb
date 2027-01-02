# frozen_string_literal: true

module Parameters
  class RoomsParametersController < ApplicationController
    include ListFiltering

    def index
      @rooms = Room.all
    end

    LOCATION_SORTS = { "id" => :id, "label" => :label }.freeze

    def list
      authorize! :read, :all

      query = Location.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "label"
                  where_prefix(query, filter[:id], filter[:value])
                else
                  query
                end
      end

      respond_to do |format|
        format.json { render json: list_json(query, params) }
      end
    end

    private

    def list_json(query, params)
      total = query.count

      query = apply_sort(query, params[:sorted], LOCATION_SORTS).page(params[:page] + 1).per(params[:pageSize])

      pages = query.total_pages

      status = query.as_json

      {
        status: status,
        pages: pages,
        total: total
      }
    end
  end
end

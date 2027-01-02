# frozen_string_literal: true

module Parameters
  class EvaluationParametersController < ApplicationController
    include ListFiltering

    def index; end

    LEVEL_SORTS = %w[id label value can_continue].index_with(&:to_sym).freeze

    def list_levels
      authorize! :read, :all

      query = EvaluationLevelRef.all

      params[:filtered].each do |filter|
        query = case filter[:id]
                when "id"
                  query.where(id: filter[:value])
                when "value"
                  query.where(value: filter[:value])
                when "can_continue"
                  query.where(can_continue: truthy_filter_value?(filter[:value]))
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

      query = apply_sort(query, params[:sorted], LEVEL_SORTS).page(params[:page] + 1).per(params[:pageSize])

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

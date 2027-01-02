# frozen_string_literal: true

class FormulesController < ApplicationController
  include ListFiltering

  LIST_SORTS = { "id" => :id, "name" => :name }.freeze

  def index
    @formules = Formule.all

    authorize! :manage, @formules

    respond_to do |format|
      format.html
      format.json { render json: list }
    end
  end

  def edit
    formule = Formule.find(params[:id])

    authorize! :edit, formule

    @formule = formule.as_json(
      include: {
        formule_items: {
          include: {
            item: {
              only: %i[id display_name]
            }
          },
          only: %i[id],
          methods: %i[is_for_kind]
        },
        formule_pricings: {
          only: %i[id price],
          include: {
            pricing_category: { only: %i[id name] },
            from_season: { only: %i[id name] },
            to_season: { only: %i[id name] }
          }
        }
      }
    )
  end

  def create
    formule_params = params.permit(:name, :description, :number_of_items, :active)
    formule = Formule.new(formule_params)

    authorize! :create, formule

    ActiveRecord::Base.transaction do
      # Save formule items
      formule_items_params = params.permit(formuleItems: %i[itemId isFamily])[:formuleItems]

      if formule_items_params.present?
        formule_items_params.each do |formule_item|
          formule.formule_items.new(
            item_type: formule_item[:isFamily] ? ActivityRefKind.name : ActivityRef.name,
            item_id: formule_item[:itemId]
          )
        end
      end

      # Save formule prices
      formule_prices_params = params.permit(formulePricings: %i[priceCategoryId price fromSeasonId
                                                                toSeasonId])[:formulePricings]

      if formule_prices_params.present?
        formule_prices_params.each do |formule_price|
          to_season = Season.find_by(id: formule_price[:toSeasonId])
          from_season = Season.find(formule_price[:fromSeasonId])
          pricing_category = PricingCategory.find(formule_price[:priceCategoryId])

          formule.formule_pricings.new(
            pricing_category_id: pricing_category.id,
            price: formule_price[:price],
            from_season_id: from_season.id,
            to_season_id: to_season&.id
          )
        end
      end

      if formule.save
        render json: formule.as_json
      else
        render json: { error: formule.errors.full_messages.join(", ") }, status: 422
        raise ActiveRecord::Rollback
      end
    end
  end

  def update
    # @type [Formule]
    formule = Formule.find(params[:id])

    authorize! :edit, formule

    formule_params = params.permit(:name, :description, :number_of_items, :active)

    ActiveRecord::Base.transaction do
      # Save formule items
      formule_items_params = params.permit(formuleItems: %i[itemId isFamily])[:formuleItems]

      formule.formule_items.destroy_all
      formule_items_params.each do |formule_item|
        formule.formule_items.create!(
          item_type: formule_item[:isFamily] ? ActivityRefKind.name : ActivityRef.name,
          item_id: formule_item[:itemId]
        )
      end

      # do not save pricings because pricings was dynamically updated in the front with formulePricingsController

      if formule.update(formule_params)
        render json: formule.as_json
      else
        render json: { errors: formule.errors.full_messages }, status: 422
        raise ActiveRecord::Rollback
      end
    end
  end

  def destroy
    formule = Formule.find(params[:id])

    authorize! :destroy, formule

    if formule.used?
      render json: {
        error: t("controllers.formules.destroy.in_use_error")
      }, status: :unprocessable_entity
      return
    end

    formule.destroy
    render json: { message: t("controllers.formules.destroy.success") }
  end

  # Archive / désarchive une formule. Une formule archivée n'est plus proposée
  # dans le parcours d'inscription mais reste liée aux inscriptions existantes.
  def archive
    formule = Formule.find(params[:id])

    authorize! :edit, formule

    formule.update!(archived_at: formule.archived? ? nil : Time.current)

    render json: formule.as_json(methods: :archived?)
  end

  private

  def list
    query = @formules

    # Parsed JSON has string keys.
    filtered = JSON.parse(params[:filtered].presence || "[]") || []

    filtered.map(&:with_indifferent_access).each do |filter|
      query = case filter[:id]
              when "activities"
                query.joins(:activity_refs).joins(:activity_ref_kinds).where(
                  "activity_refs.id = ? OR activity_ref_kinds.id = ?", filter[:value], filter[:value]
                )
              when "name", "description"
                where_prefix(query, filter[:id], filter[:value])
              else
                query
              end
    end

    sorted = JSON.parse(params[:sorted].presence || "null")
    query = apply_sort(query, sorted&.with_indifferent_access, LIST_SORTS)

    total = query.count

    query = query
            .page(params[:page].to_i)
            .per(params[:pageSize])

    pages = query.total_pages

    @formules = query.as_json(
      methods: %i[used? archived?],
      include: {
        activities: {
          only: %i[id display_name]
        }
      }
    )
    authorize! :read, @formules

    {
      data: @formules,
      pages: pages,
      total: total
    }
  end
end

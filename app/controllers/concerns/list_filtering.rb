# frozen_string_literal: true

# Helpers for list endpoints fed by client-supplied filters and sort keys. Column and sort names
# must come from an allow-list; values must always be bound.
module ListFiltering
  extend ActiveSupport::Concern

  TRUTHY_FILTER_VALUES = %w[oui yes true 1].freeze

  private

  def contains_pattern(value)
    "%#{ActiveRecord::Base.sanitize_sql_like(value.to_s)}%"
  end

  def prefix_pattern(value)
    "#{ActiveRecord::Base.sanitize_sql_like(value.to_s)}%"
  end

  # Case-insensitive "starts with" (ILIKE) on an allow-listed string column of the queried model.
  def where_prefix(query, column, value)
    query.where(query.arel_table[column].matches(prefix_pattern(value)))
  end

  # Boolean columns are filtered through free-text boxes, in any UI language.
  def truthy_filter_value?(value)
    TRUTHY_FILTER_VALUES.include?(value.to_s.strip.downcase)
  end

  def integer_string?(value)
    value.to_s.match?(/\A\d+\z/)
  end

  def sort_direction(sorted)
    sorted[:desc] ? :desc : :asc
  end

  # `allowed` maps a client sort key to a column. Unknown keys leave the query unsorted.
  def apply_sort(query, sorted, allowed)
    column = sorted && allowed[sorted[:id].to_s]

    column ? query.order(column => sort_direction(sorted)) : query
  end

  # Same, for "table.column" targets. The string form also makes Rails eager load a referenced
  # association table. The column only ever comes from `allowed`.
  def apply_qualified_sort(query, sorted, allowed)
    column = sorted && allowed[sorted[:id].to_s]

    column ? query.order("#{column} #{sort_direction(sorted)}") : query
  end
end

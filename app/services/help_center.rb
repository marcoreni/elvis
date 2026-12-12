# frozen_string_literal: true

# Loads the in-app help center content from config/help_center/<locale>.yml.
module HelpCenter
  DIR = Rails.root.join("config/help_center")
  LOCALE_FORMAT = /\A[a-z]{2}(-[A-Z]{2})?\z/

  @cache = {}
  @mutex = Mutex.new

  class << self
    def content(locale)
      locale = resolve_locale(locale.to_s)
      return load_file(locale) unless cache?

      @mutex.synchronize { @cache[locale] ||= load_file(locale) }
    end

    # An article with neither an intro nor steps is shown as "coming soon".
    def coming_soon?(article)
      article["intro"].blank? && article["steps"].blank?
    end

    private

    def resolve_locale(locale)
      fallback = I18n.default_locale.to_s
      return fallback unless locale.match?(LOCALE_FORMAT)

      available_locales.include?(locale) ? locale : fallback
    end

    # The file listing is only memoized when content is cached; in development it is re-read.
    def available_locales
      return list_locales unless cache?

      @mutex.synchronize { @available ||= list_locales }
    end

    def list_locales
      Dir.glob(DIR.join("*.yml")).map { |f| File.basename(f, ".yml") }
    end

    def load_file(locale)
      YAML.safe_load_file(DIR.join("#{locale}.yml"), freeze: true)
    end

    def cache?
      Rails.application.config.cache_classes
    end
  end
end

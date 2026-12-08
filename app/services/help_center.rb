# frozen_string_literal: true

# Loads the in-app help center content from config/help_center/<locale>.yml.
module HelpCenter
  DIR = Rails.root.join("config/help_center")
  FALLBACK_LOCALE = "fr"

  @cache = {}
  @mutex = Mutex.new

  class << self
    def content(locale)
      locale = locale.to_s
      locale = FALLBACK_LOCALE unless locale.match?(/\A[a-z]{2}\z/) && file_for(locale).exist?
      return load_file(locale) unless cache?

      @mutex.synchronize { @cache[locale] ||= load_file(locale) }
    end

    private

    def file_for(locale)
      DIR.join("#{locale}.yml")
    end

    def load_file(locale)
      YAML.safe_load_file(file_for(locale))
    end

    def cache?
      Rails.application.config.cache_classes
    end
  end
end

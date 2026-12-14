module Kaleb
  # Loads config/kaleb/catalog.yml and answers the three questions the rest of
  # KALEB asks: what can I connect, how do I create it, and which provider owns
  # this inbox. Deliberately dumb — no providers are invented here, every entry
  # is a channel Chatwoot already ships.
  module Catalog
    class UnknownProvider < StandardError; end

    PATH = Rails.root.join('config/kaleb/catalog.yml')
    ALLOWED_KEYS = %i[key name category blurb channel_classes channel_association wizard_key identity requires].freeze

    class << self
      def all
        @all ||= load_catalog
      end

      # Reload in dev / tests so edits to the YAML are picked up without a boot.
      def reload!
        @all = nil
        @by_channel_class = nil
      end

      def find(key)
        all.find { |provider| provider[:key] == key.to_s }
      end

      def find!(key)
        find(key) || raise(UnknownProvider, "Unknown KALEB provider: #{key}")
      end

      def by_channel_class
        @by_channel_class ||= all.each_with_object({}) do |provider, map|
          provider[:channel_classes].each { |klass| map[klass] = provider }
        end
      end

      def provider_for_channel_type(channel_type)
        by_channel_class[channel_type]
      end

      private

      def load_catalog
        raw = YAML.safe_load_file(PATH, permitted_classes: [], aliases: false)
        providers = Array(raw['providers']).map { |entry| normalize(entry) }
        raise ArgumentError, 'KALEB catalog is empty' if providers.empty?
        raise ArgumentError, 'KALEB catalog has duplicate keys' if providers.map { |p| p[:key] }.uniq.size != providers.size

        providers
      end

      def normalize(entry)
        provider = entry.to_h.with_indifferent_access
        extra = provider.keys.map(&:to_sym) - ALLOWED_KEYS
        raise ArgumentError, "KALEB catalog entry #{provider[:key]} has unknown keys: #{extra.join(', ')}" if extra.any?

        provider
          .merge(
            key: provider[:key].to_s,
            channel_classes: Array(provider[:channel_classes]).map(&:to_s),
            requires: Array(provider[:requires]).map(&:to_s),
            identity: provider[:identity].presence&.to_s,
            channel_association: provider[:channel_association].presence&.to_s
          )
          .symbolize_keys
      end
    end
  end
end

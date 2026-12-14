module Kaleb
  # Rebuilds the registry from the inboxes that actually exist.
  #
  # Channels connected through Chatwoot's own OAuth wizard (Facebook, Instagram,
  # TikTok, X, SMS) never pass through Kaleb::Connector, so without this the
  # catalog page would claim "not connected" while the inbox is live. Deriving
  # from reality rather than from the button that was pressed keeps the page
  # honest and needs no callback hook in each channel controller.
  class Reconciler
    def initialize(account:)
      @account = account
    end

    def call
      @account.inboxes.includes(:channel).find_each do |inbox|
        provider = Catalog.provider_for_channel_type(inbox.channel_type)
        next if provider.nil?

        upsert(inbox, provider)
      end

      @account.kaleb_connections.reset
    end

    private

    def upsert(inbox, provider)
      ref = external_ref(provider, inbox)
      row = @account.kaleb_connections.find_or_initialize_by(provider_key: provider[:key], external_ref: ref)

      row.inbox_id = inbox.id
      row.label ||= inbox.name
      row.status = 'ok' if row.new_record?
      row.last_checked_at = Time.current
      row.save! if row.new_record? || row.changed?
    end

    # The identity must resolve to the same string the Connector used, or the two
    # paths fork one connection into two rows. Some identities are inbox columns
    # (name), some are channel columns (website_url, page_id) — resolve in that
    # order and only accept real columns, since channel models also define a
    # `name` method that would silently shadow the inbox name.
    def external_ref(provider, inbox)
      attribute = provider[:identity]
      return "#{provider[:key]}:default" if attribute.blank?

      value = identity_value(inbox.channel, attribute) || identity_value(inbox, attribute)
      value.presence&.to_s || "#{provider[:key]}:inbox-#{inbox.id}"
    end

    def identity_value(record, attribute)
      return nil unless record.has_attribute?(attribute)

      record.public_send(attribute)
    end
  end
end

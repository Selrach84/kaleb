module Kaleb
  # The single place a KALEB connection is created.
  #
  # Chatwoot grows an inbox through a different controller per channel type, and
  # two of those paths already carry their own ad-hoc "does it exist?" checks.
  # KALEB's whole job is to collapse that into one idempotent call, so the
  # duplicate-inbox bug cannot come back through a new caller.
  class Connector
    class MissingParams < StandardError
      attr_reader :missing

      def initialize(missing)
        @missing = missing
        super("Missing parameters: #{missing.join(', ')}")
      end
    end

    class NotDirectlyConnectable < StandardError; end

    Result = Struct.new(:connection, :created, keyword_init: true)

    def initialize(account:, provider_key:, params: {}, user: nil)
      @account = account
      @provider = Catalog.find!(provider_key)
      @params = params.to_h.with_indifferent_access
      @user = user
    end

    def call
      ensure_connectable!
      ref = external_ref

      existing = @account.kaleb_connections.find_by(provider_key: @provider[:key], external_ref: ref)
      return Result.new(connection: touch(existing), created: false) if existing&.inbox_id

      Connection.transaction do
        channel = create_channel!
        inbox = @account.inboxes.create!(name: inbox_name, channel: channel)
        Result.new(connection: registry_row(inbox, ref), created: true)
      end
    end

    private

    def ensure_connectable!
      return if @provider[:channel_association]

      raise NotDirectlyConnectable,
            "#{@provider[:name]} is authorized through Chatwoot's #{@provider[:wizard_key]} wizard"
    end

    # Identity is what makes a connection unique per account. Providers with no
    # natural identity (a Telegram bot, an SMS number managed elsewhere) are
    # single-slot: one connection per account, which is the one-time-hit rule.
    def external_ref
      attribute = @provider[:identity]
      value = attribute && @params[attribute].to_s.strip
      return "#{@provider[:key]}:default" if attribute.blank?
      raise MissingParams, [attribute] if value.blank?

      value
    end

    def create_channel!
      missing = @provider[:requires].reject { |key| @params[key].present? }
      raise MissingParams, missing if missing.any?

      @account.public_send(@provider[:channel_association]).create!(channel_attributes)
    end

    # `requires` mixes channel columns (bot_token, phone_number) with inbox-level
    # ones (name). Only real columns reach the channel, otherwise ActiveRecord
    # raises UnknownAttributeError — which is a 500, not the 422 the caller expects.
    # Keys must be symbolised first: the catalog stores strings, Hash#slice does not
    # match a string key against a symbol.
    def channel_attributes
      channel_class = @provider[:channel_classes].first.constantize
      allowed = channel_class.attribute_names.map(&:to_sym)
      @provider[:requires].index_with { |key| @params[key] }.symbolize_keys.slice(*allowed)
    end

    def inbox_name
      @params[:name].presence || @provider[:name]
    end

    def registry_row(inbox, ref)
      row = @account.kaleb_connections.find_or_initialize_by(provider_key: @provider[:key], external_ref: ref)
      row.assign_attributes(
        inbox_id: inbox.id,
        status: 'ok',
        label: inbox.name,
        last_checked_at: Time.current,
        metadata: (row.metadata || {}).merge('created_by_user_id' => @user&.id)
      )
      row.save!
      row
    end

    # Re-connecting an existing account refreshes the row instead of creating a
    # second inbox. Returns the row so callers get the same shape either way.
    def touch(existing)
      existing.update_columns(last_checked_at: Time.current, status: 'ok', updated_at: Time.current)
      existing
    end
  end
end

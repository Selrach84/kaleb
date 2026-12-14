# KALEB connection registry.
#
# One row per (account, provider, identity). It is a *view over reality*: the
# inbox is still the source of truth for message routing, so `reconcile!` can
# rebuild this table from existing inboxes at any time. That is what lets a
# channel connected through Chatwoot's own OAuth wizard show up next to one
# connected through KALEB, with no second place to keep in sync.
# == Schema Information
#
# Table name: kaleb_connections
#
#  id              :bigint           not null, primary key
#  external_ref    :string           default(""), not null
#  label           :string
#  last_checked_at :datetime
#  metadata        :jsonb            not null
#  provider_key    :string           not null
#  status          :string           default("ok"), not null
#  created_at      :datetime         not null
#  updated_at      :datetime         not null
#  account_id      :bigint           not null
#  inbox_id        :bigint
#
# Indexes
#
#  index_kaleb_connections_on_account_id            (account_id)
#  index_kaleb_connections_on_account_provider_ref  (account_id,provider_key,external_ref) UNIQUE
#  index_kaleb_connections_on_inbox_id              (inbox_id)
#
# Foreign Keys
#
#  fk_rails_...  (account_id => accounts.id) ON DELETE => cascade
#  fk_rails_...  (inbox_id => inboxes.id) ON DELETE => nullify
#
module Kaleb
  class Connection < ApplicationRecord
    self.table_name = 'kaleb_connections'

    STATUSES = %w[pending ok reauth_required error].freeze

    belongs_to :account
    belongs_to :inbox, optional: true

    validates :provider_key, presence: true
    validates :external_ref, presence: true
    validates :status, inclusion: { in: STATUSES }
    validates :provider_key, uniqueness: { scope: %i[account_id external_ref] }

    scope :healthy, -> { where(status: 'ok') }

    def provider
      Catalog.find(provider_key)
    end

    def as_api_json
      {
        id: id,
        provider_key: provider_key,
        name: provider&.dig(:name) || provider_key.humanize,
        status: status,
        external_ref: external_ref,
        label: label,
        inbox_id: inbox_id,
        last_checked_at: last_checked_at,
        created_at: created_at
      }
    end
  end
end

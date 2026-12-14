class Api::V1::Accounts::KalebController < Api::V1::Accounts::BaseController
  before_action :authorize_admin, except: [:index]
  before_action :reconcile_registry

  # GET /api/v1/accounts/:account_id/kaleb
  # One call for the whole page: what can be connected, and what is connected.
  def index
    render json: {
      providers: providers_payload,
      connections: Current.account.kaleb_connections.order(:provider_key).map(&:as_api_json),
      summary: summary_payload
    }
  end

  # POST /api/v1/accounts/:account_id/kaleb/connections
  def create
    result = Kaleb::Connector.new(
      account: Current.account,
      provider_key: params[:provider_key],
      params: connect_params,
      user: Current.user
    ).call

    render json: { connection: result.connection.as_api_json, created: result.created },
           status: result.created ? :created : :ok
  rescue Kaleb::Catalog::UnknownProvider => e
    render json: { error: e.message }, status: :not_found
  rescue Kaleb::Connector::MissingParams => e
    render json: { error: e.message, missing: e.missing }, status: :unprocessable_entity
  rescue Kaleb::Connector::NotDirectlyConnectable => e
    render json: { error: e.message, native_setup: true }, status: :unprocessable_entity
  rescue ActiveRecord::RecordInvalid => e
    render json: { error: e.record.errors.full_messages.to_sentence }, status: :unprocessable_entity
  end

  # DELETE /api/v1/accounts/:account_id/kaleb/connections/:id
  # Disconnects for real: the inbox KALEB created is destroyed with it, so the
  # next reconcile cannot resurrect the row.
  def destroy
    connection = Current.account.kaleb_connections.find(params[:id])
    connection.inbox&.destroy!
    connection.destroy!
    head :ok
  end

  # POST /api/v1/accounts/:account_id/kaleb/connections/:id/recheck
  def recheck
    connection = Current.account.kaleb_connections.find(params[:id])
    alive = connection.inbox_id.present? && Current.account.inboxes.exists?(id: connection.inbox_id)

    connection.update!(status: alive ? 'ok' : 'error', last_checked_at: Time.current)
    render json: { connection: connection.as_api_json }
  end

  private

  def authorize_admin
    authorize Inbox, :create?
  end

  # Runs on every request so the page never shows stale state after someone
  # connects a channel in another tab (or through Chatwoot's own wizard).
  def reconcile_registry
    Kaleb::Reconciler.new(account: Current.account).call
  end

  def connect_params
    params.fetch(:connection, ActionController::Parameters.new).permit(*connectable_keys)
  end

  def connectable_keys
    @connectable_keys ||= Kaleb::Catalog.all
                                        .flat_map { |provider| provider[:requires] + [provider[:identity]].compact }
                                        .uniq
                                        .map(&:to_sym) + [:name]
  end

  def providers_payload
    connected = Current.account.kaleb_connections.to_a

    Kaleb::Catalog.all.map do |provider|
      rows = connected.select { |row| row.provider_key == provider[:key] }
      {
        key: provider[:key],
        name: provider[:name],
        category: provider[:category],
        blurb: provider[:blurb],
        wizard_key: provider[:wizard_key],
        direct: provider[:channel_association].present?,
        requires: provider[:requires],
        identity: provider[:identity],
        connected: rows.any?,
        connections: rows.map(&:as_api_json)
      }
    end
  end

  def summary_payload
    rows = Current.account.kaleb_connections.to_a
    {
      total: Kaleb::Catalog.all.size,
      connected: Kaleb::Catalog.all.count { |provider| rows.any? { |row| row.provider_key == provider[:key] } },
      healthy: rows.count { |row| row.status == 'ok' },
      needs_attention: rows.count { |row| row.status != 'ok' }
    }
  end
end

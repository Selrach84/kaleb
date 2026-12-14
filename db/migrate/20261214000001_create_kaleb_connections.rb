class CreateKalebConnections < ActiveRecord::Migration[8.0]
  def change
    create_table :kaleb_connections do |t|
      t.references :account, null: false, foreign_key: { on_delete: :cascade }
      t.references :inbox, null: true, index: false, foreign_key: { on_delete: :nullify }
      t.string :provider_key, null: false
      t.string :external_ref, null: false, default: ''
      t.string :status, null: false, default: 'ok'
      t.string :label
      t.jsonb :metadata, null: false, default: {}
      t.datetime :last_checked_at
      t.timestamps
    end

    # The one-time-hit guarantee: one connection row per provider + identity,
    # enforced by the database so a retried connect can never fork an inbox.
    add_index :kaleb_connections, %i[account_id provider_key external_ref],
              unique: true, name: 'index_kaleb_connections_on_account_provider_ref'
    add_index :kaleb_connections, :inbox_id
  end
end

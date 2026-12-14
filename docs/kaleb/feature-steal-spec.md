# KALEB — feature steal spec

Two sources mined for KALEB's next iteration. Every claim below was read from the
source (repo tree, licence files, proto schemas, docs) or from the live product UI —
not from a marketing page.

| Source | Version inspected | Evidence |
|---|---|---|
| `chattocorp/chatto` | `0428fcc` (shallow clone, 2026-12-14) | `LICENSING.md`, `REUSE.toml`, `proto/`, `docs/fdr/`, `examples/runling-bot/` |
| Composio dashboard | live, authenticated CDP session | Toolkits, Auth Configs, Triggers pages |

---

## 1 · Licence constraint (read first)

Chatto is **AGPL-3.0-or-later by default**. That covers the server, the CLI and
bundled release artefacts. Copying server internals into KALEB would force the
Chatwoot-derived fork to AGPL — not acceptable.

`LICENSING.md` + `REUSE.toml` carve out **Apache-2.0** for exactly the surfaces
worth stealing from:

```
pkg/events, pkg/jobs, pkg/natsruntime, pkg/jetstreamutil, pkg/datacrypto,
pkg/appconfig, pkg/ratelimit, packages/translatto, packages/chatto-client,
packages/api-types, schema/interchange/**, proto/**, docs/**, examples/**
```
and **MIT** for `packages/runling`.

**Rule for this repo: take the protocol and the API shape (Apache-2.0), write our
own implementation. Never copy `cli/` or server internals.** Ideas are never
licence-encumbered; that is the safe default where Apache-2.0 vs AGPL is
ambiguous.

Composio's dashboard is a product, not a repo — only the *model* is borrowed,
no code at all.

---

## 2 · Ranked steals

Ranked by (value to KALEB) ÷ (cost). Each entry says what exists today in KALEB,
what the source has, and the smallest change that captures it.

### S1 — Two-tier auth: blueprint → connected account  ★ highest value

**Source:** Composio *Auth Configs*. Verbatim: *"Auth Config is a blueprint that
defines how authentication works for a toolkit across all your users."* One Gmail
OAuth 2.0 blueprint lists three separate end-user accounts (Sarah, James, Priya).

**KALEB today:** one tier. `kaleb_connections (account_id, provider_key,
external_ref)`. The OAuth client id/secret is whichever Chatwoot global env var
happens to be set — there is no way to say *"this workspace uses our own Google
app, with these scopes, for these users."*

**Steal it as:**

```ruby
# kaleb_auth_configs
#   account_id, provider_key, mode (oauth2|api_key|s2s_oauth2|dcr_oauth|none),
#   client_id, client_secret_encrypted, scopes[], extra jsonb, enabled
```
then `kaleb_connections` gains `auth_config_id` (nullable, backfilled to the
provider default). A connection without an explicit config falls back to the
catalog default — so nothing breaks, and `Kaleb::Connector` only adds one lookup.

**Why it matters:** this is the difference between "a shared demo integration" and
"an agency running 20 client workspaces, each with its own OAuth app."

### S2 — Multi-mode auth per provider + a `management` distinction

**Source:** Composio *Toolkits* table. `AUTH` and `MANAGEMENT` are **two columns**.
Rows read `OAuth2 | S2S OAuth2`, `API Key`, `No Auth`, `DCR OAuth` — and a toolkit
can expose several modes at once (`github` + `github_mcp` with OAuth2 *and* API Key;
`notion` with OAuth2 + API Key + DCR OAuth).

**KALEB today:** `catalog.yml` carries a single scalar `auth:` field
(`instant` / `native`), so a provider can only advertise one way in.

**Steal it as:** change `auth:` → `auth_modes: []` plus `managed: true|false`
per mode, and have the UI render one button per mode. Roughly:

```yaml
- key: facebook_page
  auth_modes:
    - mode: oauth2
      managed: true          # KALEB holds the app credential
    - mode: token
      managed: false         # operator pastes a long-lived page token
```
This is a pure data change — the connector already receives a params hash.

**Why it matters:** half the "we can't connect X" support load is a provider
supporting a mode our catalog refuses to offer.

### S3 — Triggers: inbound events from connected apps

**Source:** Composio *Triggers*, verbatim: *"Triggers listen for events from
connected apps and notify your application via webhooks."* Named triggers on the
page: `New Email`, `Email Labeled`, `Draft Created`, `New Message`,
`Reaction Added`, `Channel Created`, `Issue Created`, `PR Opened`, `Push Event`.
The toolkit table carries a **`Supports Triggers` facet — 55 of 2,262 toolkits**.

**KALEB today:** zero. Connections are write-only configuration; there is no event
surface and no per-provider `supports_triggers` flag.

**Steal it as:**
- `catalog.yml` per provider: `triggers: [new_message, new_lead, ...]`
- `kaleb_triggers` (`connection_id`, `kind`, `webhook_url`, `secret`, `enabled`)
- one delivery job, HMAC-signed, retried with backoff
- UI facet: filter catalog by "supports triggers"

**Why it matters:** this is what turns KALEB from a setup screen into plumbing that
other systems build on. It is also the single largest gap versus both sources —
chatto has `bot_webhook_events.proto` and Composio has a whole page for it.

### S4 — Bot identity with delegated authority

**Source:** chatto `docs/fdr/FDR-038-bot-accounts.md` (Apache-2.0 `docs/**`).
Verbatim: *"A bot can use the normal public API within an explicit permission
allowlist, **bounded by its human owner's current authority**. It cannot sign in as
a person."* Bots are first-class accounts carrying `owner_user_id` and a visible
`BOT` badge; an outbound webhook belongs to a bot, not to a team.

**KALEB today:** `kaleb_connections.metadata.created_by_user_id` — a bare integer
with no authority model. Any admin sees every connection; nothing degrades when the
creator loses access.

**Steal it as:** `owner_user_id` on the connection + one guard in the connector:
a connection is usable only while its owner is still an active member of the
account (`AccountUser.exists?(user: owner, account:)`). Plus a `BOT` badge on rows
created by an integration rather than a human.

**Why it matters:** this is the difference between an audit trail and an authority
model, and it is ~10 lines because Chatwoot already has the membership check.

### S5 — Webhook endpoint lifecycle: enable / pause / revoke

**Source:** chatto `proto/chatto/core/evt/v1/bot_webhook_events.proto` —
`BotOutboundWebhookConfiguredEvent` / `…UpdatedEvent` / `…RevokedEvent`, with a
**stable `webhook_id` shared by creation and later settings changes** and
credentials stored *"encrypted with the bot's PII key."*

**KALEB today:** nothing to pause. Deleting a connection destroys the inbox and its
conversations — a destructive act where a temporary hold was wanted.

**Steal it as:** `status: paused` on `Kaleb::Connection` that stops delivery and
hides the inbox from routing, while keeping history. Three verbs, not one:
`pause` (reversible), `resume`, `disconnect` (destroys). Stable `webhook_id` per
endpoint so re-pointing a URL does not orphan in-flight retries.

**Why it matters:** operators are currently afraid to click disconnect, because it
throws away conversations.

### S6 — Category taxonomy with facets

**Source:** Composio ships 21 categories (`Communication 56`, `Customer Support 43`,
`Sales & CRM 118`, …) plus facets: *Instant, New, Type, Auth Type, Added To Project,
Supports Triggers, Management*.

**KALEB today:** 5 categories hardcoded in `catalog.yml`, no facets, no
"added to project" concept (everything in the catalog is always visible).

**Steal it as:** keep categories in the YAML but add the two facets that already
have data behind them — **auth type** and **supports triggers** — and one
`enabled` flag per provider so an agency can hide the 40 apps it will never use.
That last one is Composio's "Added To Project" and it is a 1-column change.

### S7 — "Instant": platform-held credentials

**Source:** Composio *Instant* — *"Run tools on Composio-hosted accounts, no user
connection needed. Calls are charged per use."* 93 toolkits, shown with a badge and
a `+87` chip.

**KALEB today:** every provider requires the operator to bring a credential.

**Steal it as:** a `hosted: true` catalog mode where KALEB uses a platform-level
credential (e.g. one shared WhatsApp test number) so a new workspace can see the
whole flow working before it owns any real credential. Guard it with a usage cap.

**Why it matters:** it converts "connect 11 apps" from a wall into a demo. Cheapest
possible onboarding win. **Lowest priority of the seven** — it needs a billing/
quota story before it is honest.

---

## 3 · What to skip, and why

| Skip | Reason |
|---|---|
| chatto's NATS/JetStream runtime (`pkg/natsruntime`, `jetstreamutil`) | KALEB is a Rails app on Sidekiq/Redis. Adopting a second message bus for 7 events buys ops cost, no capability. |
| chatto's `datacrypto` PII-key envelope | Chatwoot already has `attr_encrypted`/ActiveRecord encryption. Wire that, don't port a second scheme. |
| chatto's `schema/interchange/v1` | A versioned *export* format for a different product's objects. No reader on our side. |
| chatto's frontend / design system | Standalone, Apache-2.0, and irrelevant — KALEB renders inside Chatwoot's Vue dashboard. |
| Composio's tool execution layer | That is Pipedream's job in Viktor's model; Chatwoot's channels already own transport. KALEB is the registry, not the runner. |
| Composio's Sessions API | Scoped ephemeral tool access is an agent-runtime concept. KALEB has no agent runtime; revisit only if KALEB grows one. |

---

## 4 · Suggested order

`S2 → S5 → S1 → S3 → S4 → S6 → S7`

- **S2** and **S5** are data/status changes with no new subsystem — ship together,
  one migration, and both are immediately user-visible.
- **S1** is the first real subsystem; do it before S3 because triggers need a place
  to hang credentials.
- **S3** is the biggest build and the biggest payoff; it is also the only one that
  needs a background job and a signed-delivery path.
- **S4/S6/S7** are polish that land cheaply once the above exist.

## 5 · Not verified

- No Composio API call was made; only the dashboard UI was read. Field-level
  response shapes are unknown.
- chatto's outbound-webhook delivery semantics (retry counts, ordering guarantees)
  were read from ADR/FDR titles and the bot example README, not from the
  implementation — that code is AGPL and was deliberately not studied in depth.
- No benchmarks. Nothing here was measured against KALEB's current behaviour.

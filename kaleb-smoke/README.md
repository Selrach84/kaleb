# KALEB smoke tests

Three suites, all against a **running** Chatwoot (no mocks, no fixtures).

Prereqs: Rails up on `:3000`, Vite dev up (dev asset serving), Postgres + Redis running,
and one seeded admin account.

Seed a throwaway admin and get its access token:

```bash
bundle exec rails runner -e development - <<'RB'
acct  = Account.find_or_create_by!(name: 'KALEB Smoke')
user  = User.find_or_initialize_by(email: 'kaleb.admin@example.test')
if user.new_record?
  user.name = 'Kaleb Admin'; user.password = 'KalebSmoke!2026'
  user.confirmed_at = Time.current; user.save!
end
AccountUser.find_or_create_by!(account: acct, user: user) { |au| au.role = 'administrator' }
user.access_token || user.create_access_token!
puts "#{acct.id} #{user.reload.access_token.token}"
RB
```

## 1. API — 13 assertions

```bash
./kaleb-smoke/smoke_api.sh http://127.0.0.1:3000 <account_id> <access_token>
```

Covers: catalog loads with 11 providers; connect creates an inbox; **re-connecting the same
identity returns 200 `created:false` and leaves exactly one connection** (the one-time hit);
missing param → 422; unknown provider → 404; OAuth-only provider → 422 `native_setup`;
recheck; disconnect removes registry row **and** inbox; reconcile does not resurrect it.
Writes `results.json` next to the script.

## 2. UI render — 7 assertions

```bash
KALEB_ADMIN_EMAIL=… KALEB_ADMIN_PASSWORD=… python3 kaleb-smoke/smoke_ui.py /tmp/kaleb-ui.png
```

Launches a dedicated headless Brave on `:9224` and drives it over raw CDP: signs in, opens
`/app/accounts/<id>/settings/kaleb`, asserts the page renders, 11 provider cards exist, the
counter parses, connect buttons render, and the sidebar entry is present. Saves a screenshot.

## 3. UI connect — 5 assertions

```bash
python3 kaleb-smoke/smoke_ui_connect.py
```

Clicks Connect on the website-widget card, fills the form, submits, and proves the card flips
to Connected, the counter increments, **and the state survives a full page reload** — i.e. it
was persisted, not optimistic UI. Run after suite 2 (it reuses that browser session and needs
`website_widget` unconnected).

## Deterministic runs

The registry is a view over real inboxes, so reset between runs:

```bash
bundle exec rails runner -e development - <<'RB'
acct = Account.find(1)
Kaleb::Connection.where(account_id: acct.id).delete_all
acct.inboxes.find_each { |i| i.destroy! rescue i.delete }
puts "reset"
RB
```

Known non-flake: the first UI navigation after a Vite rebuild can 404 the module graph. Re-run
suite 2 if `kaleb_page_rendered` fails while `login_succeeded` passes.

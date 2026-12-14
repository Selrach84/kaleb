#!/usr/bin/env python3
"""KALEB UI connect test — clicks Connect, fills the form, submits, and proves
the card flips to Connected. This is the one-time-hit path through the real UI."""
import json, time, urllib.request, base64
from websocket import create_connection

PORT = 9224
URL_TEXT = "https://ui-smoke-kaleb.test"
SHOT = "/tmp/kaleb-ui-connected.png"

tabs = json.load(urllib.request.urlopen(f"http://127.0.0.1:{PORT}/json/list", timeout=5))
page = [t for t in tabs if t.get("type") == "page" and "kaleb" in t.get("url", "")][0]
ws = create_connection(page["webSocketDebuggerUrl"], timeout=60)
i = [0]


def js(expr, awaitp=False):
    i[0] += 1
    ws.send(json.dumps({"id": i[0], "method": "Runtime.evaluate",
                        "params": {"expression": expr, "returnByValue": True, "awaitPromise": awaitp}}))
    while True:
        r = json.loads(ws.recv())
        if r.get("id") == i[0]:
            res = r["result"]
            if "exceptionDetails" in res:
                raise RuntimeError(json.dumps(res["exceptionDetails"])[:300])
            return res["result"].get("value")


def wait(expr, timeout=60):
    for _ in range(timeout * 2):
        try:
            if js(expr):
                return True
        except Exception:
            pass
        time.sleep(0.5)
    return False


# Start from a fresh render: a stale DOM would make the assertions lie.
js("location.reload()", False)
time.sleep(8)
for _ in range(120):
    if js("document.querySelectorAll('[data-kaleb-provider]').length > 0"):
        break
    time.sleep(0.5)

out = []
before = js("""(() => { const m = document.body.innerText.match(/(\\d+)\\s*\\/\\s*(\\d+)\\s*connected/);
  return m ? +m[1] : -1; })()""")

# Click the Connect button on the website_widget card.
clicked = js("""(() => {
  const card = document.querySelector('[data-kaleb-provider="website_widget"]');
  if (!card) return 'no-card';
  const btn = [...card.querySelectorAll('button')].find(b => /connect/i.test(b.textContent));
  if (!btn) return 'no-button';
  btn.click(); return 'clicked';
})()""")
out.append({"test": "connect_button_clickable", "ok": clicked == "clicked", "detail": clicked})

form = wait("""!!document.querySelector('[data-kaleb-provider="website_widget"] form input[name="website_url"]')""", 20)
out.append({"test": "credential_form_opens", "ok": form})

if form:
    js("""(() => {
      const el = document.querySelector('[data-kaleb-provider="website_widget"] form input[name="website_url"]');
      const setter = Object.getOwnPropertyDescriptor(el.constructor.prototype, 'value').set;
      setter.call(el, %s);
      el.dispatchEvent(new Event('input', { bubbles: true }));
      el.dispatchEvent(new Event('change', { bubbles: true }));
      return true;
    })()""" % json.dumps(URL_TEXT))

    js("""(() => {
      const form = document.querySelector('[data-kaleb-provider="website_widget"] form');
      form.requestSubmit();
      return true;
    })()""")

    flipped = wait("""(() => {
      const card = document.querySelector('[data-kaleb-provider="website_widget"]');
      return card && /Connected/.test(card.innerText);
    })()""", 60)
    out.append({"test": "card_flips_to_connected", "ok": flipped})

after = js("""(() => { const m = document.body.innerText.match(/(\\d+)\\s*\\/\\s*(\\d+)\\s*connected/);
  return m ? +m[1] : -1; })()""")
out.append({"test": "summary_count_incremented", "ok": after == before + 1,
            "detail": f"{before} -> {after}"})

# Reload to prove persistence (not just optimistic UI state).
js("location.reload()", False)
time.sleep(6)
persisted = wait("""(() => {
  const card = document.querySelector('[data-kaleb-provider="website_widget"]');
  return card && /Connected/.test(card.innerText);
})()""", 60)
out.append({"test": "connected_state_persists_after_reload", "ok": persisted})

i[0] += 1
ws.send(json.dumps({"id": i[0], "method": "Page.captureScreenshot", "params": {"format": "png"}}))
while True:
    r = json.loads(ws.recv())
    if r.get("id") == i[0]:
        open(SHOT, "wb").write(base64.b64decode(r["result"]["data"]))
        break

print(json.dumps({"tests": out, "screenshot": SHOT,
                  "passed": sum(1 for t in out if t["ok"]),
                  "failed": sum(1 for t in out if not t["ok"])}, indent=1))

#!/usr/bin/env python3
"""KALEB UI smoke test — drives a dedicated headless Brave over raw CDP.

Logs in with the seeded smoke-test account, opens the KALEB page, and asserts the
catalog rendered. Saves a screenshot for the report. Prints JSON.
"""
import base64, json, os, subprocess, sys, time, urllib.request
from websocket import create_connection

PORT = 9224
PROFILE = "/tmp/kaleb-brave-profile"
BASE = "http://localhost:3000"
EMAIL = os.environ["KALEB_ADMIN_EMAIL"]
PASSWORD = os.environ["KALEB_ADMIN_PASSWORD"]
SHOT = sys.argv[1] if len(sys.argv) > 1 else "/tmp/kaleb-ui.png"

BRAVE = "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser"


def cdp_http(path, method="GET"):
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}{path}", method=method)
    return urllib.request.urlopen(req, timeout=10)


def launch():
    try:
        cdp_http("/json/version")
        return
    except Exception:
        pass
    subprocess.Popen(
        [BRAVE, "--headless=new", f"--remote-debugging-port={PORT}",
         "--remote-allow-origins=*", "--no-first-run", "--no-default-browser-check",
         f"--user-data-dir={PROFILE}", "about:blank"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(60):
        try:
            cdp_http("/json/version")
            return
        except Exception:
            time.sleep(1)
    raise RuntimeError("headless Brave did not expose CDP")


class Tab:
    def __init__(self):
        tab = json.load(cdp_http("/json/new?about:blank", "PUT"))
        self.target = tab["id"]
        self.ws = create_connection(tab["webSocketDebuggerUrl"], timeout=60)
        self.id = 0
        self.send("Page.enable")
        self.send("Runtime.enable")

    def send(self, method, **params):
        self.id += 1
        self.ws.send(json.dumps({"id": self.id, "method": method, "params": params}))
        while True:
            msg = json.loads(self.ws.recv())
            if msg.get("id") == self.id:
                if "error" in msg:
                    raise RuntimeError(f"{method}: {msg['error']}")
                return msg.get("result", {})

    def js(self, expr):
        r = self.send("Runtime.evaluate", expression=expr, returnByValue=True, awaitPromise=True)
        if "exceptionDetails" in r:
            raise RuntimeError(json.dumps(r["exceptionDetails"])[:300])
        return r.get("result", {}).get("value")

    def goto(self, url, wait=3.0):
        self.send("Page.navigate", url=url)
        time.sleep(wait)

    def wait_for(self, expr, timeout=30):
        for _ in range(timeout * 2):
            try:
                if self.js(expr):
                    return True
            except Exception:
                pass
            time.sleep(0.5)
        return False

    def shot(self, path):
        data = self.send("Page.captureScreenshot", format="png")["data"]
        open(path, "wb").write(base64.b64decode(data))


FILL = """(sel, val) => {
  const el = document.querySelector(sel);
  if (!el) return false;
  const setter = Object.getOwnPropertyDescriptor(
    el.constructor.prototype, 'value').set;
  setter.call(el, val);
  el.dispatchEvent(new Event('input', { bubbles: true }));
  el.dispatchEvent(new Event('change', { bubbles: true }));
  return true;
}"""

results = []


def check(name, ok, detail=None):
    results.append({"test": name, "ok": bool(ok), "detail": detail})
    print(("PASS " if ok else "FAIL ") + name)


def main():
    launch()
    tab = Tab()
    tab.goto(f"{BASE}/app/login", wait=10)
    # Either the login form renders, or an existing session redirects us into the
    # app. Waiting on the disjunction avoids racing a redirect against the form.
    ready = tab.wait_for(
      "!!document.querySelector('input[name=email_address]') || location.pathname.includes('/app/accounts')",
      120
    )
    already_in = bool(tab.js("location.pathname.includes('/app/accounts')"))
    if not ready:
        tab.shot(SHOT)
        check("login_form_rendered", False, "neither login form nor signed-in redirect appeared")
        return
    if already_in:
        check("login_form_rendered", True, "session already authenticated")
    else:
        check("login_form_rendered", True)
        tab.js(f"({FILL})('input[name=email_address], input[type=email]', {json.dumps(EMAIL)})")
        tab.js(f"({FILL})('input[type=password]', {json.dumps(PASSWORD)})")
        tab.js("""(() => {
          const btn = [...document.querySelectorAll('button')]
            .find(b => b.type === 'submit' || /sign in|log in|continue|login/i.test(b.textContent));
          if (btn) { btn.click(); return true; }
          return false;
        })()""")

    logged_in = tab.wait_for("location.pathname.includes('/app/accounts')", 60)
    check("login_succeeded", logged_in, tab.js("location.pathname"))

    tab.goto(f"{BASE}/app/accounts/1/settings/kaleb", wait=8)
    rendered = tab.wait_for("document.body.innerText.includes('KALEB connections')", 45)
    # The catalog arrives over XHR after the shell renders — wait for real content.
    loaded = tab.wait_for("document.querySelectorAll('[data-kaleb-provider]').length > 0", 60)
    check("kaleb_page_rendered", rendered and loaded,
          (tab.js("document.body.innerText.slice(0,200)") or "")[:200])

    cards = tab.js("document.querySelectorAll('[data-kaleb-provider]').length") or 0
    check("eleven_provider_cards", cards == 11, f"cards={cards}")

    summary = tab.js("""(() => {
      const t = document.body.innerText;
      const m = t.match(/(\\d+)\\s*\\/\\s*(\\d+)\\s*connected/);
      return m ? {connected: +m[1], total: +m[2]} : null;
    })()""")
    check("summary_counter_present", bool(summary), summary)

    has_connect = tab.js("""(() => [...document.querySelectorAll('button')]
        .some(b => /^connect$/i.test(b.textContent.trim())))()""")
    check("connect_buttons_present", has_connect)

    sidebar = tab.js("document.body.innerText.includes('Connections')")
    check("sidebar_entry_visible", sidebar)

    tab.shot(SHOT)
    print(json.dumps({"tests": results, "screenshot": SHOT,
                      "passed": sum(1 for r in results if r["ok"]),
                      "failed": sum(1 for r in results if not r["ok"])}, indent=1))


if __name__ == "__main__":
    main()

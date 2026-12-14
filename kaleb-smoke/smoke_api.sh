#!/bin/bash
# KALEB API smoke test — real HTTP against a running Chatwoot.
# Usage: ./smoke_api.sh <base_url> <account_id> <api_token>
# Emits JSON lines to results.json so the report can quote real output.
set -uo pipefail

BASE="${1:-http://localhost:3000}"
ACC="${2:?account id}"
TOK="${3:?access token}"
URL="$BASE/api/v1/accounts/$ACC/kaleb"
OUT="$(dirname "$0")/results.json"
: > "$OUT"

pass=0; fail=0

rec() { # name expected_http actual_http ok detail
  local ok="false"; [ "$2" = "$3" ] && ok="true"
  if [ "$ok" = "true" ]; then pass=$((pass+1)); else fail=$((fail+1)); fi
  python3 - "$1" "$2" "$3" "$ok" "$5" "$4" >> "$OUT" <<'PY'
import json,sys
name,expected,actual,ok,detail,body=sys.argv[1:7]
try: parsed=json.loads(body)
except Exception: parsed=body[:400]
def num(v):
    try: return int(v)
    except Exception: return v
print(json.dumps({"test":name,"ok":ok=="true","expected_http":num(expected),
                  "actual_http":num(actual),"body":parsed}))
PY
}

call() { # method url data -> "HTTPCODE<TAB>BODY"
  if [ -n "${3:-}" ]; then
    curl -s -o /tmp/kaleb_body -w '%{http_code}' -X "$1" "$2" \
      -H "api_access_token: $TOK" -H 'Content-Type: application/json' -d "$3"
  else
    curl -s -o /tmp/kaleb_body -w '%{http_code}' -X "$1" "$2" -H "api_access_token: $TOK"
  fi
  printf '\t%s' "$(cat /tmp/kaleb_body)"
}

echo "== 1. catalog loads =="
R=$(call GET "$URL")
code=${R%%$'\t'*}; body=${R#*$'\t'}
rec "catalog_returns_11_providers" 200 "$code" "$body" ""
n=$(echo "$body" | python3 -c 'import sys,json;print(len(json.load(sys.stdin)["providers"]))' 2>/dev/null || echo 0)
rec "catalog_provider_count_is_11" 11 "$n" '{"providers":'"$n"'}' ""

echo "== 2. connect website widget (creates inbox) =="
R=$(call POST "$URL/connections" '{"provider_key":"website_widget","connection":{"website_url":"https://acme-kaleb.test"}}')
code=${R%%$'\t'*}; body=${R#*$'\t'}
rec "connect_website_widget_201" 201 "$code" "$body" ""
FIRST_ID=$(echo "$body" | python3 -c 'import sys,json;print(json.load(sys.stdin)["connection"]["id"])' 2>/dev/null || echo "")

echo "== 3. ONE-TIME HIT: same identity again must NOT duplicate =="
R=$(call POST "$URL/connections" '{"provider_key":"website_widget","connection":{"website_url":"https://acme-kaleb.test"}}')
code=${R%%$'\t'*}; body=${R#*$'\t'}
rec "reconnect_same_identity_200" 200 "$code" "$body" ""
created=$(echo "$body" | python3 -c 'import sys,json;print(json.load(sys.stdin)["created"])' 2>/dev/null || echo "")
rec "reconnect_reports_created_false" "False" "$created" "$body" ""

echo "== 4. inbox count proves no duplicate inbox =="
R=$(call GET "$URL")
code=${R%%$'\t'*}; body=${R#*$'\t'}
cnt=$(echo "$body" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(sum(len(p["connections"]) for p in d["providers"]))' 2>/dev/null || echo -1)
rec "registry_has_exactly_1_connection" 1 "$cnt" '{"connections":'"$cnt"'}' ""

echo "== 5. second provider (api bridge) =="
R=$(call POST "$URL/connections" '{"provider_key":"api_bridge","connection":{"name":"Slack bridge"}}')
code=${R%%$'\t'*}; body=${R#*$'\t'}
rec "connect_api_bridge_201" 201 "$code" "$body" ""

echo "== 6. missing required param is rejected =="
R=$(call POST "$URL/connections" '{"provider_key":"email_inbox","connection":{}}')
code=${R%%$'\t'*}; body=${R#*$'\t'}
rec "missing_param_422" 422 "$code" "$body" ""

echo "== 7. unknown provider is rejected =="
R=$(call POST "$URL/connections" '{"provider_key":"not_a_real_app","connection":{}}')
code=${R%%$'\t'*}; body=${R#*$'\t'}
rec "unknown_provider_404" 404 "$code" "$body" ""

echo "== 8. OAuth-only provider routes to native setup =="
R=$(call POST "$URL/connections" '{"provider_key":"facebook_page","connection":{}}')
code=${R%%$'\t'*}; body=${R#*$'\t'}
rec "facebook_requires_native_422" 422 "$code" "$body" ""

echo "== 9. recheck =="
if [ -n "$FIRST_ID" ]; then
  R=$(call POST "$URL/connections/$FIRST_ID/recheck")
  code=${R%%$'\t'*}; body=${R#*$'\t'}
  rec "recheck_returns_ok" 200 "$code" "$body" ""
fi

echo "== 10. disconnect removes connection AND inbox =="
if [ -n "$FIRST_ID" ]; then
  R=$(call DELETE "$URL/connections/$FIRST_ID")
  code=${R%%$'\t'*}; body=${R#*$'\t'}
  rec "disconnect_200" 200 "$code" "$body" ""
fi

echo "== 11. reconcile does not resurrect disconnected row =="
R=$(call GET "$URL")
code=${R%%$'\t'*}; body=${R#*$'\t'}
cnt=$(echo "$body" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(sum(len(p["connections"]) for p in d["providers"]))' 2>/dev/null || echo -1)
rec "after_disconnect_1_remains" 1 "$cnt" '{"connections":'"$cnt"'}' ""

echo
echo "PASS=$pass FAIL=$fail"
python3 - "$OUT" "$pass" "$fail" <<'PY'
import json,sys
rows=[json.loads(l) for l in open(sys.argv[1]) if l.strip()]
summary={"passed":int(sys.argv[2]),"failed":int(sys.argv[3]),"total":len(rows)}
open(sys.argv[1],"w").write(json.dumps({"summary":summary,"tests":rows},indent=1))
print("wrote",sys.argv[1],summary)
PY
[ "$fail" -eq 0 ]

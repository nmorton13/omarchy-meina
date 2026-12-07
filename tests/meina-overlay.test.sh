#!/usr/bin/env bash
# Tests for meina-overlay.sh with a stub curl: no network, no real credential.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
client="$here/meina-overlay.sh"
sandbox="$(mktemp -d)"
trap 'rm -rf -- "$sandbox"' EXIT
mkdir -p "$sandbox/bin" "$sandbox/home"
token="meina_agent_$(printf 'A%.0s' {1..43})"

# The stub records argv and stdin, then prints $STUB_BODY (or fails with $STUB_EXIT).
cat >"$sandbox/bin/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$STUB_DIR/argv"
cat >"$STUB_DIR/stdin"
[[ -z "${STUB_EXIT:-}" ]] || exit "$STUB_EXIT"
printf '%s' "${STUB_BODY:-{\}}"
EOF
chmod 755 "$sandbox/bin/curl"

export PATH="$sandbox/bin:$PATH" HOME="$sandbox/home" STUB_DIR="$sandbox"
unset XDG_CONFIG_HOME
export MEINA_OVERLAY_CONFIG="$sandbox/home/.config/meina/overlay.json"

pass=0
fail() { printf 'FAIL: %s\n' "$1" >&2; exit 1; }
ok() { pass=$((pass + 1)); }
expect_fail() { if "$@" >/dev/null 2>&1; then fail "expected failure: ${*:2}"; fi; ok; }
write_config() {
  mkdir -p "$(dirname "$MEINA_OVERLAY_CONFIG")"
  printf '{"base":"%s","workspaceId":"%s","token":"%s"}' "$1" "$2" "$3" >"$MEINA_OVERLAY_CONFIG"
  chmod "${4:-600}" "$MEINA_OVERLAY_CONFIG"
}

# check: no config, loose permissions, plain http, bad ids all fail without curl.
expect_fail "$client" check
write_config https://meina.example wsp_1234 "$token" 644
expect_fail "$client" check
write_config http://meina.example wsp_1234 "$token"
expect_fail "$client" check
expect_fail "$client" status-view
[[ ! -e "$sandbox/argv" ]] || fail "curl ran for a plain-http base"; ok
write_config https://meina.example 'wsp_../x' "$token"
expect_fail "$client" check
write_config https://meina.example wsp_1234 not-a-token
expect_fail "$client" check
write_config http://localhost:8787 wsp_1234 "$token"
"$client" check || fail "loopback http should pass"; ok
write_config https://meina.example/ wsp_1234 "$token"
"$client" check || fail "valid config should pass"; ok

# Reads: right URL, token only on stdin, https-only protocol.
STUB_BODY='{"active":null}' "$client" status-view >"$sandbox/out"
[[ "$(cat "$sandbox/out")" == '{"active":null}' ]] || fail "body not passed through"; ok
grep -qx 'https://meina.example/v1/workspaces/wsp_1234/status' "$sandbox/argv" || fail "status URL"; ok
! grep -q "$token" "$sandbox/argv" || fail "token leaked into argv"; ok
grep -q "Authorization: Bearer $token" "$sandbox/stdin" || fail "token not sent on stdin"; ok
grep -qx '=https' "$sandbox/argv" || fail "https-only proto"; ok
! grep -q 'Idempotency-Key' "$sandbox/argv" || fail "reads need no idempotency key"; ok

"$client" open >/dev/null
grep -qx 'https://meina.example/v1/workspaces/wsp_1234/open' "$sandbox/argv" || fail "open URL"; ok

"$client" notes --project 'edward & co/x' >/dev/null
grep -qx 'https://meina.example/v1/workspaces/wsp_1234/entries?type=note&limit=50&project=edward%20%26%20co%2Fx' "$sandbox/argv" || fail "notes URL encoding"; ok
"$client" notes >/dev/null
grep -qx 'https://meina.example/v1/workspaces/wsp_1234/entries?type=note&limit=50' "$sandbox/argv" || fail "notes URL"; ok
expect_fail "$client" notes extra
"$client" notes --project --limit >/dev/null # a flag-like project name stays a value
grep -qx 'https://meina.example/v1/workspaces/wsp_1234/entries?type=note&limit=50&project=--limit' "$sandbox/argv" || fail "flag-like project"; ok

# close: PATCH with an idempotency key; ids are validated before any request.
"$client" close 42 >/dev/null
grep -qx 'PATCH' "$sandbox/argv" || fail "close method"; ok
grep -q '^Idempotency-Key: overlay-[0-9a-f]\{32\}$' "$sandbox/argv" || fail "close idempotency key"; ok
grep -qx 'https://meina.example/v1/workspaces/wsp_1234/entries/42/close' "$sandbox/argv" || fail "close URL"; ok
rm -f "$sandbox/argv"
expect_fail "$client" close 3/4
expect_fail "$client" close 0
[[ ! -e "$sandbox/argv" ]] || fail "curl ran for an invalid id"; ok

# HTTP failures surface as a nonzero exit.
STUB_EXIT=22 expect_fail "$client" open
expect_fail "$client" arbitrary

# setup: https links only, response must match the link's server, file is private.
rm -f "$MEINA_OVERLAY_CONFIG"
expect_fail "$client" setup http://meina.example/a/abc
expect_fail "$client" setup 'https://meina.example/a/abc;rm'
STUB_BODY="{\"base\":\"https://evil.example\",\"workspaceId\":\"wsp_1\",\"token\":\"$token\"}" \
  expect_fail "$client" setup https://meina.example/a/abc
[[ ! -e "$MEINA_OVERLAY_CONFIG" ]] || fail "mismatched setup wrote a config"; ok
STUB_BODY="{\"base\":\"https://meina.example\",\"workspaceId\":\"wsp_1\",\"token\":\"$token\",\"label\":\"x\"}" \
  "$client" setup https://meina.example/a/abc >"$sandbox/out"
! grep -q "$token" "$sandbox/out" || fail "setup printed the token"; ok
mode="$(stat -c %a "$MEINA_OVERLAY_CONFIG" 2>/dev/null || stat -f %Lp "$MEINA_OVERLAY_CONFIG")"
[[ "$mode" == 600 ]] || fail "config mode $mode"; ok
[[ "$(jq -c 'keys' "$MEINA_OVERLAY_CONFIG")" == '["base","token","workspaceId"]' ]] || fail "config keeps only needed fields"; ok
"$client" check || fail "saved config should pass check"; ok
expect_fail "$client" setup https://meina.example/a/abc # won't overwrite

printf 'meina-overlay.sh: %d checks passed\n' "$pass"

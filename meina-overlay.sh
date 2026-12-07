#!/usr/bin/env bash
# Meina for Omarchy: the only code that talks to Meina.
#
#   meina-overlay.sh setup <setup-link>   save an agent credential (run once, by hand)
#   meina-overlay.sh check                exit 0 if the saved credential looks usable (no network)
#   meina-overlay.sh status-view          GET /v1/workspaces/{ws}/status
#   meina-overlay.sh open                 GET /v1/workspaces/{ws}/open
#   meina-overlay.sh notes [--project P]  GET /v1/workspaces/{ws}/entries?type=note&limit=50
#   meina-overlay.sh close <id>           PATCH /v1/workspaces/{ws}/entries/{id}/close
#
# Responses go to stdout unchanged; errors are one short line on stderr.
# The token never appears in argv: curl reads the header from stdin.
set -euo pipefail
umask 077

config="${MEINA_OVERLAY_CONFIG:-${XDG_CONFIG_HOME:-$HOME/.config}/meina/overlay.json}"
NOTES_LIMIT=50

die() {
  printf 'meina-overlay: %s\n' "$1" >&2
  exit "${2:-1}"
}

# https:// anywhere; plain http:// only for loopback (local development).
safe_base() {
  [[ "$1" =~ ^https://[A-Za-z0-9.-]+(:[0-9]+)?/?$ ]] ||
    [[ "$1" =~ ^http://(localhost|127\.0\.0\.1|\[::1\])(:[0-9]+)?/?$ ]]
}
valid_workspace() { [[ "$1" =~ ^wsp_[A-Za-z0-9-]{1,64}$ ]]; }
valid_token() { [[ "$1" =~ ^meina_agent_[A-Za-z0-9_-]{20,128}$ ]]; }

file_mode() {
  stat -c %a "$1" 2>/dev/null || stat -f %Lp "$1"
}

load_config() {
  [[ -f "$config" && ! -L "$config" ]] || die "not set up: run meina-overlay.sh setup <link>" 3
  local mode
  mode="$(file_mode "$config")"
  [[ "$mode" == 600 || "$mode" == 400 ]] || die "$config must be private (chmod 600)" 3
  base="$(jq -er '.base | strings' "$config" 2>/dev/null)" || die "config has no base" 3
  workspace="$(jq -er '.workspaceId | strings' "$config" 2>/dev/null)" || die "config has no workspaceId" 3
  token="$(jq -er '.token | strings' "$config" 2>/dev/null)" || die "config has no token" 3
  safe_base "$base" || die "base must be https://" 3
  valid_workspace "$workspace" || die "config has an invalid workspaceId" 3
  valid_token "$token" || die "config has an invalid token" 3
  base="${base%/}"
}

# api METHOD PATH: prints the response body; fails on any non-2xx status.
api() {
  local proto=https
  [[ "$base" == http://* ]] && proto=http
  local -a extra=()
  if [[ "$1" != GET ]]; then
    extra=(-H "Idempotency-Key: overlay-$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')")
  fi
  printf 'header = "Authorization: Bearer %s"\n' "$token" |
    curl -fsS --proto "=$proto" --max-time 12 -K - \
      -X "$1" -H 'Accept: application/json' ${extra[@]+"${extra[@]}"} \
      "$base/v1/workspaces/$workspace$2" ||
    die "request failed"
}

uri() { jq -rn --arg v "$1" '$v | @uri'; }

setup() {
  local link="${1:-}" body origin
  [[ "$link" =~ ^(https://[A-Za-z0-9.-]+(:[0-9]+)?)/a/[A-Za-z0-9_-]+$ ]] ||
    die "expected a Meina setup link like https://meina.example/a/..."
  origin="${BASH_REMATCH[1]}"
  [[ ! -e "$config" ]] || die "$config already exists; remove it first to replace it"
  body="$(curl -fsS --proto =https --max-time 20 -H 'Accept: application/json' "$link" </dev/null)" ||
    die "couldn't redeem the setup link (links work once and expire after an hour)"
  base="$(jq -er '.base | strings' <<<"$body" 2>/dev/null)" || die "unexpected setup response"
  workspace="$(jq -er '.workspaceId | strings' <<<"$body" 2>/dev/null)" || die "unexpected setup response"
  token="$(jq -er '.token | strings' <<<"$body" 2>/dev/null)" || die "unexpected setup response"
  [[ "${base%/}" == "$origin" ]] || die "setup response points at a different server"
  valid_workspace "$workspace" && valid_token "$token" || die "unexpected setup response"
  mkdir -p "$(dirname "$config")"
  local tmp="$config.tmp.$$"
  jq -n --arg base "${base%/}" --arg ws "$workspace" --arg token "$token" \
    '{base: $base, workspaceId: $ws, token: $token}' >"$tmp"
  chmod 600 "$tmp"
  mv -f "$tmp" "$config"
  printf 'Saved the Meina credential for %s to %s\n' "$workspace" "$config"
}

command -v jq >/dev/null || die "jq is required"
action="${1:-}"
shift || true
case "$action" in
  setup)
    setup "$@"
    ;;
  check)
    load_config
    ;;
  status-view)
    load_config
    api GET /status
    ;;
  open)
    load_config
    api GET /open
    ;;
  notes)
    query="?type=note&limit=$NOTES_LIMIT"
    if [[ "${1:-}" == --project ]]; then
      [[ -n "${2:-}" && ${#2} -le 200 ]] || die "invalid project"
      query+="&project=$(uri "$2")"
    elif [[ $# -gt 0 ]]; then
      die "usage: notes [--project NAME]"
    fi
    load_config
    api GET "/entries$query"
    ;;
  close)
    [[ "${1:-}" =~ ^[1-9][0-9]{0,15}$ ]] || die "invalid id"
    load_config
    api PATCH "/entries/$1/close"
    ;;
  *)
    die "usage: meina-overlay.sh setup <link> | check | status-view | open | notes [--project NAME] | close <id>" 2
    ;;
esac

#!/usr/bin/env bash
# inventaire-pve.sh
# SPDX-License-Identifier: MIT
# A lancer en root sur l'hote Proxmox VE.
# Usage :
#   ./inventaire-pve.sh [fichier.json]   inventaire JSON (defaut : ./pve-inventory.json)
#   ./inventaire-pve.sh --ps             liste dans le terminal, facon docker ps
#   ./inventaire-pve.sh --init           installe jq automatiquement s'il manque (apt install -y jq)
#
# Fait avec <3 en France avec Mistral AI

set -euo pipefail

OUT="pve-inventory.json"
PS_MODE=0
INIT_MODE=0
for arg in "$@"; do
  case "$arg" in
    --ps|-l) PS_MODE=1 ;;
    --init) INIT_MODE=1 ;;
    *) OUT="$arg" ;;
  esac
done

# palette (desactivee hors terminal ou avec NO_COLOR) - ESC reel via $'...'
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  C_RESET=$'\033[0m'; C_BOLD=$'\033[1m'
  C_RED=$'\033[31m'; C_GREEN=$'\033[32m'; C_YELLOW=$'\033[33m'
  C_BLUE=$'\033[34m'; C_CYAN=$'\033[36m'; C_MAGENTA=$'\033[35m'
else
  C_RESET=''; C_BOLD=''; C_RED=''; C_GREEN=''; C_YELLOW=''; C_BLUE=''; C_CYAN=''; C_MAGENTA=''
fi

banner() {
  printf '%s%s\n' "$C_MAGENTA$C_BOLD" '██████╗ ██╗   ██╗███████╗ ██╗███╗   ██╗██╗   ██╗'
  printf '%s%s\n' "$C_MAGENTA$C_BOLD" '██╔══██╗██║   ██║██╔════╝  ██║████╗  ██║██║   ██║'
  printf '%s%s\n' "$C_MAGENTA$C_BOLD" '██████╔╝╚██╗ ██╔╝█████╗   ██║██╔██╗ ██║╚██╗ ██╔╝'
  printf '%s%s\n' "$C_MAGENTA$C_BOLD" '██╔═══╝  ╚████╔╝ ██╔══╝   ██║██║╚██╗██║ ╚████╔╝'
  printf '%s%s\n' "$C_MAGENTA$C_BOLD" '██║       ╚██╔╝  ███████╗ ██║██║ ╚████║  ╚██╔╝'
  printf '%s%s\n' "$C_MAGENTA$C_BOLD" '╚═╝        ╚═╝   ╚══════╝ ╚═╝╚═╝  ╚═══╝   ╚═╝'
  printf '%s\n' "${C_CYAN}inventaire des services Proxmox VE (hote + CT + VM)${C_RESET}"
}

step() { printf '%s %s\n' "${C_CYAN}${C_BOLD}[*]${C_RESET}" "$1"; }
ok()   { printf '%s %s\n' "${C_GREEN}${C_BOLD}[+]${C_RESET}" "$1"; }
warn() { printf '%s %s\n' "${C_YELLOW}${C_BOLD}[!]${C_RESET}" "$1"; }
err()  { printf '%s %s\n' "${C_RED}${C_BOLD}[x]${C_RESET}" "$1"; }

banner

step "Verification des dependances"
if ! command -v jq >/dev/null 2>&1; then
  if [ "$INIT_MODE" = "1" ]; then
    step "Installation de jq (apt install -y jq)"
    apt-get update
    apt-get install -y jq
    ok "jq installe"
  else
    err "jq est requis mais absent. Relance avec --init : ./inventaire-pve.sh --init"
    exit 1
  fi
else
  ok "jq present"
fi
if command -v nmap >/dev/null 2>&1; then
  ok "nmap present (scan des VM sans agent)"
else
  warn "nmap absent : les VM sans qemu-guest-agent n'auront pas de services detectes"
fi

# services et processus consideres comme la base Linux (exclus du resultat)
BASE_RX='^(systemd|dbus|rsyslog|cron|crond|atd|getty|agetty|sshd|udevd|journald|logind|kmod|haveged|rngd|acpid)'

TMP=$(mktemp)
trap 'rm -f "$TMP"' EXIT

# barre de progression : 1 (hote) + CT + VM
TOTAL=$(( 1 + $(pct list 2>/dev/null | awk 'NR > 1' | wc -l) + $(qm list 2>/dev/null | awk 'NR > 1' | wc -l) ))
DONE=0
SHOW_PROGRESS=0
[ -t 2 ] && SHOW_PROGRESS=1

progress() {
  [ "$SHOW_PROGRESS" = "1" ] || return 0
  DONE=$((DONE + 1))
  local pct=$(( DONE * 100 / TOTAL ))
  local filled=$(( DONE * 30 / TOTAL ))
  local fb="" eb=""
  local i
  for ((i = 0; i < filled; i++)); do fb="${fb}#"; done
  for ((i = filled; i < 30; i++)); do eb="${eb}-"; done
  printf '\r[%s%s%s%s%s] %d/%d (%d%%) ' "$C_GREEN" "$fb" "$C_RED" "$eb" "$C_RESET" "$DONE" "$TOTAL" "$pct" >&2
}

ips_of() {
  # $1 = vmid, $2 = type (lxc|qemu), $3 = hostname -> ips separees par des virgules
  local vmid="$1" type="$2" host="$3" ips=""
  if [ "$type" = "qemu" ]; then
    ips=$(qm guest cmd "$vmid" network-get-interfaces 2>/dev/null \
      | jq -r '[.. | .["ip-addresses"]? // empty | .[] | select(."ip-type" == "ipv4") | ."ip-address"] | unique | join(",")' 2>/dev/null || true)
  else
    ips=$(pct exec "$vmid" -- sh -c 'hostname -I 2>/dev/null; ip -4 -o addr show scope global 2>/dev/null | awk "{print \$4}" | cut -d/ -f1' 2>/dev/null \
      | tr ' ' '\n' | grep -E '^[0-9]+(\.[0-9]+){3}$' | sort -u | paste -sd, - || true)
  fi
  ips=$(echo "$ips" | tr ',' '\n' | grep -E '^[0-9]+(\.[0-9]+){3}$' | grep -v '^127\.' | sort -u | paste -sd, - || true)
  if [ -z "$ips" ] && [ -n "$host" ]; then
    # repli : baux DHCP de l'hote (dnsmasq integre a PVE)
    ips=$(awk -v h="$host" '$4 == h || $5 == h {print $3}' /var/lib/misc/dnsmasq.leases 2>/dev/null | sort -u | paste -sd, - || true)
  fi
  echo "$ips"
}

services_of() {
  # $1 = vmid, $2 = type (pve|lxc|qemu), $3 = ips -> services non-base, un par ligne
  local vmid="$1" type="$2" ips="$3" out=""
  local scan='systemctl list-units --type=service --state=running --no-legend --no-pager 2>/dev/null | awk "{print \$1}"; ss -tlnpH 2>/dev/null | sed -n "s/.*users:((\"\\([^\"]*\\)\".*/\\1/p"'
  if [ "$type" = "pve" ]; then
    out=$(sh -c "$scan" 2>/dev/null | sort -u | grep -viE "$BASE_RX" || true)
  elif [ "$type" = "lxc" ]; then
    out=$(pct exec "$vmid" -- sh -c "$scan" 2>/dev/null | sort -u | grep -viE "$BASE_RX" || true)
  fi
  if [ -z "$out" ] && [ -n "$ips" ] && command -v nmap >/dev/null 2>&1; then
    # repli pour les VM sans agent : noms de services via nmap -sV
    out=$(nmap -Pn -sV --top-ports 200 $(echo "$ips" | tr ',' ' ') 2>/dev/null \
      | awk '$2 == "open" {print $3}' | sort -u | grep -viE "$BASE_RX" || true)
  fi
  echo "$out"
}

to_json() { printf '%s' "$1" | jq -R 'select(length > 0)' | jq -sc .; }

emit() {
  # $1 id, $2 type, $3 hostname, $4 status, $5 ips, $6 services (JSON)
  jq -cn --arg id "$1" --arg type "$2" --arg hostname "$3" --arg status "$4" --arg ips "$5" --argjson services "$6" \
    '{id: $id, type: $type, hostname: $hostname, status: $status, ips: ($ips | split(",") | map(select(length > 0))), services: $services}' >> "$TMP"
  progress
}

NB_CT=$(pct list 2>/dev/null | awk 'NR > 1' | wc -l)
NB_VM=$(qm list 2>/dev/null | awk 'NR > 1' | wc -l)

step "Inventaire de l'hote PVE"
HOST_IPS=$(ip -4 -o addr show scope global | awk '{print $4}' | cut -d/ -f1 | sort -u | paste -sd, - || true)
HOST_SERVICES=$(services_of "" "pve" "$HOST_IPS")
emit "host" "pve" "$(hostname)" "running" "$HOST_IPS" "$(to_json "$HOST_SERVICES")"
ok "hote $(hostname) : $(printf '%s' "$HOST_SERVICES" | grep -c . || true) service(s) non-base"

step "Scan des containers LXC ($NB_CT)"
for vmid in $(pct list 2>/dev/null | awk 'NR > 1 {print $1}'); do
  hostname=$(pct config "$vmid" 2>/dev/null | awk -F': *' '/^hostname:/ {print $2}' || true)
  status=$(pct status "$vmid" 2>/dev/null | awk '{print $2}' || true)
  ips=""; services=""
  if [ "$status" = "running" ]; then
    ips=$(ips_of "$vmid" "lxc" "$hostname")
    services=$(services_of "$vmid" "lxc" "$ips")
  fi
  emit "$vmid" "lxc" "${hostname:-}" "$status" "$ips" "$(to_json "$services")"
done

step "Scan des machines virtuelles QEMU ($NB_VM)"
for vmid in $(qm list 2>/dev/null | awk 'NR > 1 {print $1}'); do
  hostname=$(qm config "$vmid" 2>/dev/null | awk -F': *' '/^(name|hostname):/ {print $2}' | head -n1 || true)
  status=$(qm status "$vmid" 2>/dev/null | awk '{print $2}' || true)
  ips=""; services=""
  if [ "$status" = "running" ]; then
    ips=$(ips_of "$vmid" "qemu" "$hostname")
    services=$(services_of "$vmid" "qemu" "$ips")
  fi
  emit "$vmid" "qemu" "${hostname:-}" "$status" "$ips" "$(to_json "$services")"
done

[ "$SHOW_PROGRESS" = "1" ] && printf '\n' >&2

step "Generation du resultat"
if [ "$PS_MODE" = "1" ]; then
  if command -v column >/dev/null 2>&1; then
    { printf '%s\n' "${C_BOLD}${C_CYAN}ID\tTYPE\tHOSTNAME\tSTATUS\tIPS\tSERVICES${C_RESET}"
      jq -r '[.id, .type, .hostname, .status, (.ips | join(" ")), (.services | join(","))] | @tsv' "$TMP"
    } | column -t -s "$(printf '\t')"
  else
    printf '%s\n' "${C_BOLD}${C_CYAN}ID\tTYPE\tHOSTNAME\tSTATUS\tIPS\tSERVICES${C_RESET}"
    jq -r '[.id, .type, .hostname, .status, (.ips | join(" ")), (.services | join(","))] | @tsv' "$TMP"
  fi
  ok "$(jq -s 'length' "$TMP") entree(s), $(jq -s '[.[] | select(.status == "running")] | length' "$TMP") en cours d'execution"
  exit 0
fi

jq -s '.' "$TMP" > "$OUT"
ok "$OUT ecrit : $(jq 'length' "$OUT") entree(s), $(jq '[.[] | select(.status == "running")] | length' "$OUT") en cours d'execution"

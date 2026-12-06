#!/usr/bin/env bash
# Zakłada / usuwa strefę projektu w lokalnym BIND (zastępuje bind9-update-playbook.yaml).
#   bind-zone.sh add <strefa>   – idempotentne: istniejąca strefa zostaje nietknięta (z rekordami)
#   bind-zone.sh del <strefa>
set -euo pipefail

action=${1:?add|del}
zone=${2:?strefa, np. c1d.edu.local}

conf=/etc/named/configs/named.edu.local.zones
db=/etc/named/zones/db.${zone}
begin="# <<<------ BEGIN DOMAIN: ${zone}"
end="# <<<------ END DOMAIN: ${zone}"

case "$action" in
add)
  if grep -q "zone \"${zone}\"" "$conf"; then
    echo "bind-zone: ${zone} już istnieje"
    exit 0
  fi
  install -o named -g named -m 0644 /etc/named/zones/named.localhost "$db"
  rm -f "${db}.jnl"
  cat >>"$conf" <<EOF
${begin}
zone "${zone}" IN {
  type master;
  file "${db}";
  update-policy {
    grant tsig-key zonesub any;
  };
};
${end}
EOF
  named-checkconf
  rndc reconfig
  # reconfig wraca przed załadowaniem strefy – bez czekania pierwsze dynamic update dostają REFUSED
  for _ in $(seq 30); do
    rndc zonestatus "$zone" >/dev/null 2>&1 && break
    sleep 1
  done
  rndc zonestatus "$zone" >/dev/null
  sleep 2
  echo "bind-zone: dodano ${zone}"
  ;;
del)
  if ! grep -qxF "$begin" "$conf"; then
    echo "bind-zone: brak bloku ${zone} (pomijam)"
    exit 0
  fi
  awk -v b="$begin" -v e="$end" '$0==b{skip=1} !skip{print} $0==e{skip=0}' "$conf" >"${conf}.tmp"
  cat "${conf}.tmp" >"$conf" && rm -f "${conf}.tmp"
  named-checkconf
  rndc reconfig
  rm -f "$db" "${db}.jnl"
  echo "bind-zone: usunięto ${zone}"
  ;;
*)
  echo "użycie: $0 add|del <strefa>" >&2
  exit 2
  ;;
esac

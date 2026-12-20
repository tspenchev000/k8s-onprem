#!/usr/bin/env bash
# Create the test OUs, users and groups. Existing ones are left alone.
set -euo pipefail

ou() {
  samba-tool ou list | grep -qxF "OU=$1" || { samba-tool ou add "OU=$1,$BASE_DN"; echo "created $1"; }
}
user() { # name password extra-options...
  local name="$1" password="$2"
  shift 2
  samba-tool user show "$name" >/dev/null 2>&1 && return
  samba-tool user create "$name" "$password" "$@"
  echo "created $name"
}
group() { # name [member]
  samba-tool group show "$1" >/dev/null 2>&1 || { samba-tool group add "$1" --groupou=OU=Groups; echo "created $1"; }
  [[ -n "${2:-}" ]] || return 0
  samba-tool group listmembers "$1" | grep -qxF "$2" || { samba-tool group addmembers "$1" "$2"; echo "created member $2"; }
}

ou Staff
ou Groups
ou Service

# Ordinary domain user: enough to read users and groups.
user "$BIND_USER" "$BIND_PASSWORD" --userou=OU=Service
samba-tool user setexpiry "$BIND_USER" --noexpiry >/dev/null

mail="$(echo "${BASE_DN#DC=}" | sed 's/,DC=/./g')"
for u in alice bob carol dave; do
  user "$u" "$TEST_PASSWORD" --userou=OU=Staff --given-name="${u^}" --surname=Test --mail-address="$u@$mail"
done

group "$RO_GROUP" alice
group "$RW_GROUP" bob
# dave gets read access through a nested group; carol is in no group.
group SG-TEAM-SUPPORT dave
group "$RO_GROUP" SG-TEAM-SUPPORT
# Cluster administrators: no test user, members are added by hand.
group "$ADMINS_GROUP"

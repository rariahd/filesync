#!/usr/bin/env bash
set -euo pipefail

# Install master's public key into syncuser authorized_keys if provided
if [[ -f "/authorized_keys/master.pub" ]]; then
  install -o syncuser -g syncuser -m 700 -d /home/syncuser/.ssh
  install -o syncuser -g syncuser -m 600 /authorized_keys/master.pub /home/syncuser/.ssh/authorized_keys
fi

# Auto-register to master (HTTP) with simple retry/backoff
MASTER_URL=${MASTER_URL:-http://master:8080/register}
HOSTNAME_SELF=${HOSTNAME_SELF:-$(hostname -s)}
USER_SELF=${USER_SELF:-syncuser}
PORT_SELF=${PORT_SELF:-22}

attempt=0
max_attempts=${REGISTER_MAX_RETRIES:-20}
while (( attempt < max_attempts )); do
  if curl -sS -m 5 -H 'Content-Type: application/json' -d "{\"host\":\"${HOSTNAME_SELF}\",\"user\":\"${USER_SELF}\",\"port\":${PORT_SELF}}" "${MASTER_URL}" | grep -q '"ok": true'; then
    echo "registered to master: ${HOSTNAME_SELF}"
    break
  fi
  attempt=$((attempt+1))
  sleep $(( 2 + attempt ))
done

# Ensure host keys exist
ssh-keygen -A

exec /usr/sbin/sshd -D -e

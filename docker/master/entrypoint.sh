#!/usr/bin/env bash
set -euo pipefail

# Ensure hosts file exists
: > /app/hosts.txt || true

# Start lightweight registration server
exec python3 /app/register_server.py

# 100MB Sync Demo (rsync + SSH)

A tiny, reliable setup to pull a 100MB file from many "on-prem" servers into one master using rsync over SSH. Includes a simple file-based queue, retries with backoff, resume support, and Docker Compose to spin up 50 servers + 1 master locally.

## What you get

- Master container with:
  - `scripts/pull_onprem_rsync.sh` (rsync-only, resume, retries, parallel workers)
  - Bind-mounted data/logs/queue directories
- 50 server containers (simulating on-prem nodes):
  - Each runs `sshd` + `rsync`
  - A user `syncuser` with a 100MB file at `/home/syncuser/file_to_download.txt`
- Private Docker network so master can reach servers by hostname: `server01`..`server50`

## Quick start

1) Create SSH keypair for the master

```bash
mkdir -p ssh data logs sync_queue
ssh-keygen -t ed25519 -N "" -f ssh/id_ed25519
```

2) Build and start the stack

```bash
docker compose build
docker compose up -d
```

3) Exec into the master

```bash
docker exec -it master bash
```

4) Enqueue all servers and run workers

```bash
cd /app
./pull_onprem_rsync.sh enqueue \
  --hosts /app/hosts.txt \
  --user syncuser \
  --port 22 \
  --ssh-key /ssh/id_ed25519 \
  --remote-file /home/syncuser/file_to_download.txt \
  --bwlimit 500  # optional KB/s

# run with 10 parallel workers
./pull_onprem_rsync.sh run -j 10
```

5) Check results

- Downloaded files: `/app/data/<host>/file_to_download.txt`
- Logs per host: `/app/logs/<host>.log`
- Queue folders: `/app/sync_queue/{pending,running,done,failed}`

## Useful commands

- Status

```bash
./pull_onprem_rsync.sh status
```

- Requeue failed or a specific host

```bash
./pull_onprem_rsync.sh requeue failed
./pull_onprem_rsync.sh requeue host server07
```

- Clean local queue + logs (does not remove files already downloaded)

```bash
./pull_onprem_rsync.sh clean
```

## Tuning & Env vars

- Concurrency: `-j N` or `CONCURRENCY=N` (default 4)
- Retries: `MAX_RETRIES` (default 6)
- SSH timeout: `SSH_CONNECT_TIMEOUT` (default 10s)
- Bandwidth limit: `--bwlimit KBPS` (0 = unlimited)
- Remote user: `--user` or `SSH_USER`
- SSH port: `--port` or `SSH_PORT`
- SSH key: `--ssh-key` or `SSH_KEY`
- Remote file: `--remote-file` or `REMOTE_FILE` (default `$HOME/file_to_download.txt` inside the container)

## Notes

- The script uses rsync with `--partial --inplace` so interrupted transfers resume.
- Host keys are accepted on first connect (`StrictHostKeyChecking=accept-new`). Tweak for your security policy.
- This setup is meant for local testing. In real deployments, point the master to your actual servers/addresses and adjust credentials accordingly.

## Project layout

- `scripts/pull_onprem_rsync.sh` – the sync and queue logic
- `docker-compose.yml` – 50 servers + 1 master
- `docker/master` – master image (ssh client + rsync)
- `docker/server` – server image (sshd + rsync + 100MB file)
- `hosts.txt` – list of all server hostnames
- `ssh/` – your keypair goes here (mounted into master and servers)
- `data/`, `logs/`, `sync_queue/` – bind-mounted runtime folders

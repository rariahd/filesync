FROM debian:stable-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    bash ca-certificates openssh-client rsync coreutils python3 python3-pip \
    && rm -rf /var/lib/apt/lists/*
WORKDIR /app
COPY scripts/pull_onprem_rsync.sh /app/pull_onprem_rsync.sh
RUN chmod +x /app/pull_onprem_rsync.sh
COPY docker/master/register_server.py /app/register_server.py
RUN pip3 install --no-cache-dir flask
# Volumes
# /ssh -> place id_ed25519 and id_ed25519.pub
# /app/data, /app/logs, /app/sync_queue
VOLUME ["/ssh", "/app/data", "/app/logs", "/app/sync_queue"]
ENV PATH="/app:${PATH}"
COPY docker/master/entrypoint.sh /usr/local/bin/master-entrypoint.sh
RUN chmod +x /usr/local/bin/master-entrypoint.sh
EXPOSE 8080
ENTRYPOINT ["/usr/local/bin/master-entrypoint.sh"]

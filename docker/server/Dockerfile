FROM debian:stable-slim
RUN apt-get update && apt-get install -y --no-install-recommends \
    openssh-server rsync ca-certificates bash coreutils curl \
    && rm -rf /var/lib/apt/lists/*

# Create syncuser and prepare SSH
RUN useradd -m -s /bin/bash syncuser && \
    mkdir -p /var/run/sshd /home/syncuser/.ssh && \
    chown -R syncuser:syncuser /home/syncuser/.ssh && chmod 700 /home/syncuser/.ssh

# Default sshd config tweaks
RUN sed -ri 's/^#?PasswordAuthentication .*/PasswordAuthentication no/' /etc/ssh/sshd_config && \
    sed -ri 's/^#?PermitRootLogin .*/PermitRootLogin prohibit-password/' /etc/ssh/sshd_config && \
    sed -ri 's#^#Include /etc/ssh/sshd_config.d/*.conf\n#' /etc/ssh/sshd_config

# Prepare data file (simulate 100MB)
RUN fallocate -l 100M /home/syncuser/file_to_download.txt || dd if=/dev/zero of=/home/syncuser/file_to_download.txt bs=1M count=100 && \
    chown syncuser:syncuser /home/syncuser/file_to_download.txt

COPY entrypoint.sh /usr/local/bin/entrypoint.sh
RUN chmod +x /usr/local/bin/entrypoint.sh

EXPOSE 22
VOLUME ["/authorized_keys"]
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]

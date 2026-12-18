#!/usr/bin/env bash
set -euo pipefail

echo "==> [common] Preparing Rocky Linux 10.3 base environment on $(hostname)..."

# 1. Timezone & NTP
timedatectl set-timezone Asia/Taipei || true

# 2. Idempotent /etc/hosts cluster resolution
HOSTS_MARKER_BEGIN="# BEGIN MYSQL-WORKSHOP HOSTS"
HOSTS_MARKER_END="# END MYSQL-WORKSHOP HOSTS"

if grep -q "$HOSTS_MARKER_BEGIN" /etc/hosts; then
  sed -i "/$HOSTS_MARKER_BEGIN/,/$HOSTS_MARKER_END/d" /etc/hosts
fi

cat <<'EOF' >> /etc/hosts
# BEGIN MYSQL-WORKSHOP HOSTS
192.168.56.100 galera-vip
192.168.56.15  lb1
192.168.56.16  lb2
192.168.56.10  node0
192.168.56.11  node1
192.168.56.12  node2
# END MYSQL-WORKSHOP HOSTS
EOF

# 3. Upgrade system packages to Rocky Linux 10.3 & install essential admin/SELinux tools
dnf upgrade -y --releasever=10.3 || dnf upgrade -y
dnf install -y \
  curl \
  chrony \
  firewalld \
  iproute \
  jq \
  policycoreutils-python-utils \
  procps-ng

systemctl enable --now chronyd firewalld

echo "==> [common] OS Release: $(cat /etc/redhat-release)"
echo "==> [common] SELinux Mode: $(getenforce)"

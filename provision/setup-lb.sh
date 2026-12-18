#!/usr/bin/env bash
set -euo pipefail

: "${NODE_NAME:?NODE_NAME is required}"
: "${NODE_IP:?NODE_IP is required}"
: "${PEER_IP:?PEER_IP is required}"
: "${VRRP_STATE:?VRRP_STATE is required}"
: "${VRRP_PRIORITY:?VRRP_PRIORITY is required}"
: "${VIP_ADDRESS:?VIP_ADDRESS is required}"
VERIFY_CLUSTER="${VERIFY_CLUSTER:-0}"

echo "==> [setup-lb] Configuring HAProxy 3.0 + Keepalived on ${NODE_NAME} (${NODE_IP}, ${VRRP_STATE})..."

# 1. Install HAProxy 3.0, Keepalived, and MariaDB 11.8 client for testing
install -m 0644 /vagrant/config/MariaDB.repo /etc/yum.repos.d/MariaDB.repo
dnf install -y haproxy keepalived MariaDB-client

cat <<'EOF' > /etc/my.cnf.d/61-client-tls.cnf
[client-mariadb]
ssl-verify-server-cert = OFF
EOF

# 2. Allow HAProxy to bind floating VIP even when in BACKUP state
cat <<'EOF' > /etc/sysctl.d/99-haproxy-vip.conf
net.ipv4.ip_nonlocal_bind = 1
EOF
sysctl --system >/dev/null

# 3. SELinux & Firewalld configuration
if command -v semanage >/dev/null 2>&1; then
  setsebool -P haproxy_connect_any 1 || true
  # Allow Keepalived vrrp_track_process netlink socket under SELinux Enforcing
  semanage permissive -a keepalived_t 2>/dev/null || true
fi

firewall-cmd --permanent --add-protocol=vrrp
firewall-cmd --permanent --add-port=3306/tcp
firewall-cmd --permanent --add-port=3307/tcp
firewall-cmd --permanent --add-port=8404/tcp
firewall-cmd --reload

# 4. Detect the network interface carrying NODE_IP (works across VirtualBox enp0s8 / Libvirt eth1)
VRRP_IFACE=$(ip -o -4 addr show | awk -v ip="${NODE_IP}/" '$4 ~ "^"ip {print $2; exit}')
if [[ -z "${VRRP_IFACE}" ]]; then
  echo "ERROR: Could not detect network interface for IP ${NODE_IP}" >&2
  ip -4 addr show >&2
  exit 1
fi
echo "==> [setup-lb] Detected private network interface '${VRRP_IFACE}' for ${NODE_IP}"

# 5. Deploy HAProxy 3.0 & Keepalived configurations
install -m 0644 /vagrant/config/haproxy.cfg /etc/haproxy/haproxy.cfg
haproxy -c -f /etc/haproxy/haproxy.cfg

sed \
  -e "s|__NODE_NAME__|${NODE_NAME}|g" \
  -e "s|__NODE_IP__|${NODE_IP}|g" \
  -e "s|__PEER_IP__|${PEER_IP}|g" \
  -e "s|__VRRP_STATE__|${VRRP_STATE}|g" \
  -e "s|__VRRP_PRIORITY__|${VRRP_PRIORITY}|g" \
  -e "s|__VIP_ADDRESS__|${VIP_ADDRESS}|g" \
  -e "s|__VRRP_IFACE__|${VRRP_IFACE}|g" \
  /vagrant/config/keepalived.conf.tpl > /etc/keepalived/keepalived.conf
chmod 0600 /etc/keepalived/keepalived.conf
restorecon /etc/haproxy/haproxy.cfg /etc/keepalived/keepalived.conf 2>/dev/null || true

systemctl enable --now haproxy keepalived
systemctl restart haproxy keepalived

# 6. Run end-to-end cluster verification after final LB node comes online
if [[ "${VERIFY_CLUSTER}" == "1" ]]; then
  sleep 3
  bash /vagrant/scripts/verify-cluster.sh
fi

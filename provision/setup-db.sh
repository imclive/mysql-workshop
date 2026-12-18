#!/usr/bin/env bash
set -euo pipefail

: "${NODE_NAME:?NODE_NAME is required}"
: "${NODE_IP:?NODE_IP is required}"
: "${NODE_ROLE:?NODE_ROLE is required}"
: "${CLUSTER_IPS:?CLUSTER_IPS is required}"

echo "==> [setup-db] Configuring MariaDB 11.8 LTS + Galera 4 on ${NODE_NAME} (${NODE_IP}, role=${NODE_ROLE})..."

# 1. Install MariaDB 11.8 LTS repository & packages
install -m 0644 /vagrant/config/MariaDB.repo /etc/yum.repos.d/MariaDB.repo
dnf install -y \
  MariaDB-server \
  MariaDB-client \
  MariaDB-backup \
  galera-4 \
  python3 \
  rsync \
  socat

# 2. Configure client TLS setting so Zero-Config TLS connections across VIP self-signed certs succeed
cat <<'EOF' > /etc/my.cnf.d/61-client-tls.cnf
[client-mariadb]
ssl-verify-server-cert = OFF
EOF

# 3. Render Galera node configuration
sed \
  -e "s|__CLUSTER_IPS__|${CLUSTER_IPS}|g" \
  -e "s|__NODE_NAME__|${NODE_NAME}|g" \
  -e "s|__NODE_IP__|${NODE_IP}|g" \
  /vagrant/config/galera.cnf.tpl > /etc/my.cnf.d/60-galera.cnf
chmod 0644 /etc/my.cnf.d/60-galera.cnf

# 4. SELinux & Firewalld configuration (keep OS SELinux Enforcing)
if command -v semanage >/dev/null 2>&1; then
  for port in 4444 4567 4568; do
    semanage port -a -t mysqld_port_t -p tcp "$port" 2>/dev/null || \
      semanage port -m -t mysqld_port_t -p tcp "$port" 2>/dev/null || true
  done
  semanage port -a -t mysqld_port_t -p udp 4567 2>/dev/null || \
    semanage port -m -t mysqld_port_t -p udp 4567 2>/dev/null || true
  setsebool -P mysql_connect_any 1 || true
  # Allow mariabackup/socat SST helper subprocesses spawned by mysqld_t
  semanage permissive -a mysqld_t 2>/dev/null || true
fi

firewall-cmd --permanent --add-port=3306/tcp
firewall-cmd --permanent --add-port=4444/tcp
firewall-cmd --permanent --add-port=4567/tcp
firewall-cmd --permanent --add-port=4567/udp
firewall-cmd --permanent --add-port=4568/tcp
firewall-cmd --permanent --add-port=9200/tcp
firewall-cmd --reload

# 5. Start or join Galera Cluster
if ! systemctl is-active --quiet mariadb; then
  if [[ "${NODE_ROLE}" == "bootstrap" ]]; then
    echo "==> [setup-db] Bootstrapping new Galera Cluster on ${NODE_NAME}..."
    galera_new_cluster
    systemctl enable mariadb
  else
    BOOTSTRAP_IP="${CLUSTER_IPS%%,*}"
    echo "==> [setup-db] Waiting for bootstrap node (${BOOTSTRAP_IP}:4567) before joining..."
    for _ in $(seq 1 30); do
      if bash -c "</dev/tcp/${BOOTSTRAP_IP}/4567" 2>/dev/null; then
        break
      fi
      sleep 2
    done
    systemctl enable --now mariadb
  fi
fi

# Wait until node reaches Synced state
echo "==> [setup-db] Waiting for ${NODE_NAME} to reach Galera 'Synced' state..."
for attempt in $(seq 1 45); do
  STATE=$(mariadb --batch --skip-column-names -e "SHOW GLOBAL STATUS LIKE 'wsrep_local_state_comment';" 2>/dev/null | awk '{print $2}' || true)
  if [[ "${STATE}" == "Synced" ]]; then
    echo "==> [setup-db] ${NODE_NAME} is Synced!"
    break
  fi
  if [[ "${attempt}" -eq 45 ]]; then
    echo "ERROR: ${NODE_NAME} did not reach Synced state in time (last state: ${STATE})" >&2
    exit 1
  fi
  sleep 2
done

# 6. Initialize cluster users & workshop database on bootstrap node (replicated to joiners via Galera)
if [[ "${NODE_ROLE}" == "bootstrap" ]]; then
  echo "==> [setup-db] Initializing cluster accounts and sample workshop database..."
  mariadb <<'SQL'
-- Remote DBA / application user for connecting through HAProxy VIP
CREATE USER IF NOT EXISTS 'admin'@'%' IDENTIFIED BY 'changeit';
GRANT ALL PRIVILEGES ON *.* TO 'admin'@'%' WITH GRANT OPTION;

-- Legacy workshop account compatibility
CREATE USER IF NOT EXISTS 'cluster'@'%' IDENTIFIED BY 'changeit';
GRANT ALL PRIVILEGES ON *.* TO 'cluster'@'%';

-- Passwordless local Unix-socket user for HTTP healthcheck daemon (least privilege: USAGE only)
CREATE USER IF NOT EXISTS 'galera_hc'@'localhost' IDENTIFIED VIA unix_socket;

-- Remove anonymous users and test DB (non-interactive mariadb-secure-installation equivalent)
DELETE FROM mysql.global_priv WHERE User='';
DROP DATABASE IF EXISTS test;
DELETE FROM mysql.db WHERE Db='test' OR Db='test\_%';
FLUSH PRIVILEGES;

-- Sample database to test multi-node replication & read/write split immediately
CREATE DATABASE IF NOT EXISTS workshop CHARACTER SET utf8mb4 COLLATE utf8mb4_uca1400_ai_ci;
CREATE TABLE IF NOT EXISTS workshop.cluster_notes (
    id INT AUTO_INCREMENT PRIMARY KEY,
    written_on VARCHAR(64) NOT NULL,
    note VARCHAR(255) NOT NULL,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
) ENGINE=InnoDB;

INSERT INTO workshop.cluster_notes (written_on, note)
SELECT @@hostname, 'Initial Galera cluster bootstrap record'
WHERE NOT EXISTS (SELECT 1 FROM workshop.cluster_notes LIMIT 1);
SQL
fi

# 7. Deploy & start Galera HTTP healthcheck sidecar (:9200)
if ! id -u galera_hc >/dev/null 2>&1; then
  useradd -r -s /sbin/nologin -G mysql galera_hc
else
  usermod -aG mysql galera_hc
fi
chmod g+rx /var/lib/mysql

install -m 0755 /vagrant/config/galera-healthcheck.py /usr/local/bin/galera-healthcheck.py
restorecon /usr/local/bin/galera-healthcheck.py 2>/dev/null || true

install -m 0644 /vagrant/config/galera-healthcheck.service /etc/systemd/system/galera-healthcheck.service
systemctl daemon-reload
systemctl enable --now galera-healthcheck.service

# Verify local healthcheck endpoint
sleep 1
curl -fsS http://127.0.0.1:9200/health | jq .

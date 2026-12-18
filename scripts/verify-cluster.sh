#!/usr/bin/env bash
set -euo pipefail

VIP="${VIP_ADDRESS:-192.168.56.100}"
DB_USER="${DB_USER:-admin}"
DB_PASS="${DB_PASS:-changeit}"

echo "=================================================================="
echo " MariaDB 11.8 Galera + HAProxy 3.0 + Keepalived Cluster Check"
echo "=================================================================="

echo ""
echo "[1/4] Checking Galera HTTP Healthcheck (:9200) on all DB nodes..."
for host in 192.168.56.10 192.168.56.11 192.168.56.12; do
  printf "  - %-14s : " "${host}"
  curl -fsS "http://${host}:9200/health"
done

echo ""
echo "[2/4] Testing WRITE endpoint via Floating VIP (${VIP}:3306)..."
for attempt in $(seq 1 10); do
  if bash -c "</dev/tcp/${VIP}/3306" 2>/dev/null; then
    break
  fi
  sleep 1
done
WRITER_HOST=$(mariadb -h "${VIP}" -P 3306 -u "${DB_USER}" -p"${DB_PASS}" --batch --skip-column-names \
  -e "INSERT INTO workshop.cluster_notes (written_on, note) VALUES (@@hostname, CONCAT('Verified via VIP at ', NOW())); SELECT @@hostname, VARIABLE_VALUE FROM information_schema.GLOBAL_STATUS WHERE UPPER(VARIABLE_NAME)='WSREP_CLUSTER_SIZE';")
echo "  Active Writer & Cluster Size -> ${WRITER_HOST}"

echo ""
echo "[3/4] Testing READ load-balancing via Floating VIP (${VIP}:3307)..."
for i in 1 2 3 4 5 6; do
  READER_HOST=$(mariadb -h "${VIP}" -P 3307 -u "${DB_USER}" -p"${DB_PASS}" --batch --skip-column-names \
    -e "SELECT CONCAT(@@hostname, ' (rows=', COUNT(*), ')') FROM workshop.cluster_notes;")
  echo "  Query #${i} served by -> ${READER_HOST}"
done

echo ""
echo "[4/4] HAProxy Monitoring Endpoints:"
echo "  - VIP Stats UI       : http://${VIP}:8404/stats      (monitor / changeit)"
echo "  - VIP Prometheus     : http://${VIP}:8404/metrics"
echo "  - Host lb1 Stats UI  : http://localhost:8404/stats   (monitor / changeit)"
echo "  - Host lb2 Stats UI  : http://localhost:8405/stats   (monitor / changeit)"
echo "=================================================================="
echo " Cluster verification PASSED!"
echo "=================================================================="

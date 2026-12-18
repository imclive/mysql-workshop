# mysql-workshop — MariaDB 11.8 Galera Cluster 高可用實驗室 (Rocky Linux 10.3)

使用 **Vagrant** 一鍵全自動部署 **Rocky Linux 10.3** 上的高可用資料庫叢集架構，整合：
- **MariaDB 11.8 LTS + Galera 4**：3 節點同步多主複製叢集（採用 `mariabackup` 非阻塞 SST 與自動暫時性 SST 帳號）
- **Galera HTTP Healthcheck Sidecar (`:9200`)**：即時檢查 `wsrep_local_state=Synced` 與 `read_only` 狀態，自動隔離失步節點
- **HAProxy 3.0**：提供 **讀寫分離**（`:3306` 單主寫入防死結自動故障轉移、`:3307` 多節點讀取負載平衡）、連線自動切斷保護（`on-marked-down shutdown-sessions`）與內建 Prometheus `/metrics`
- **Keepalived (Unicast VRRP)**：雙負載平衡節點（`lb1` / `lb2`）共用浮動虛擬 IP `192.168.56.100`，並透過核心 `vrrp_track_process` 監控 HAProxy 行程
- **安全性保留**：全程維持 Rocky Linux 10.3 `SELinux=Enforcing` 與 `firewalld` 啟用狀態

---

## 架構拓樸

```mermaid
flowchart TD
    Client["應用程式 / MariaDB Client"] --> VIP["Keepalived 浮動 VIP<br/>192.168.56.100"]
    VIP -->|MASTER priority 101| LB1["lb1 (192.168.56.15)<br/>HAProxy 3.0 + Keepalived"]
    VIP -.->|BACKUP priority 100| LB2["lb2 (192.168.56.16)<br/>HAProxy 3.0 + Keepalived"]

    LB1 & LB2 -->|":3306 Write (Single-Writer + Failover)"| N0["node0 (192.168.56.10)<br/>MariaDB 11.8 + Galera 4"]
    LB1 & LB2 -.->|":3306 Backup Writers"| N1["node1 (192.168.56.11)<br/>MariaDB 11.8 + Galera 4"] & N2["node2 (192.168.56.12)<br/>MariaDB 11.8 + Galera 4"]
    LB1 & LB2 -->|":3307 Read (leastconn)"| N0 & N1 & N2

    N0 <-->|"Galera Replication (:4567/:4568) & Mariabackup SST (:4444)"| N1
    N1 <-->|"Galera Replication (:4567/:4568) & Mariabackup SST (:4444)"| N2
    N0 <-->|"Galera Replication (:4567/:4568) & Mariabackup SST (:4444)"| N2
```

### 節點與資源配置

| 節點名稱 | IP 位址 | 角色 | 預設規格 | 說明 |
| :--- | :--- | :--- | :--- | :--- |
| **galera-vip** | `192.168.56.100` | 浮動虛擬 IP | - | 對外唯一連線入口（由 Keepalived 動態漂移） |
| **lb1** | `192.168.56.15` | HAProxy + Keepalived `MASTER` | 1 vCPU / 512 MB | 預設持有 VIP，Host 轉發 `:8404`, `:13306`, `:13307` |
| **lb2** | `192.168.56.16` | HAProxy + Keepalived `BACKUP` | 1 vCPU / 512 MB | 熱備援負載平衡器，Host 轉發 `:8405` |
| **node0** | `192.168.56.10` | Galera Bootstrap / 預設寫入主節點 | 2 vCPU / 1024 MB | 自動執行 `galera_new_cluster` 並初始化帳號 |
| **node1** | `192.168.56.11` | Galera 叢集節點 | 2 vCPU / 1024 MB | 自動透過 `mariabackup` SST 加入叢集 |
| **node2** | `192.168.56.12` | Galera 叢集節點 | 2 vCPU / 1024 MB | 自動透過 `mariabackup` SST 加入叢集 |

### 服務連接埠與預設帳號

| 服務入口 | 連線位址 | 用途 | 預設帳號 / 密碼 |
| :--- | :--- | :--- | :--- |
| **資料庫寫入 (Write)** | `192.168.56.100:3306`（或 Host `127.0.0.1:13306`） | 單主寫入（避免多主寫入鎖衝突，故障秒級切換） | `admin` / `changeit` |
| **資料庫讀取 (Read)** | `192.168.56.100:3307`（或 Host `127.0.0.1:13307`） | 3 節點 `leastconn` 讀取負載平衡 | `admin` / `changeit` |
| **HAProxy 監控面板** | `http://192.168.56.100:8404/stats`（或 `http://localhost:8404/stats`） | 即時檢視節點狀態與流量統計 | `monitor` / `changeit` |
| **Prometheus 指標** | `http://192.168.56.100:8404/metrics` | HAProxy 3.0 內建指標匯出端點 | 免驗證 |
| **Galera 健康檢查** | `http://192.168.56.10~12:9200/health` | JSON 回傳節點 `Synced` 與 `read_only` 狀態 | 免驗證 |

---

## 快速開始（一鍵全自動部署）

### 先決條件
- [Vagrant](https://developer.hashicorp.com/vagrant) `>= 2.3`
- [VirtualBox](https://www.virtualbox.org/) `>= 7.0`（Linux 主機亦支援 `vagrant-libvirt`）
- 主機可用記憶體建議至少 **4.5 GB**（3 台 DB 共 3 GB + 2 台 LB 共 1 GB）

### 啟動叢集

```bash
git clone https://github.com/imclive/mysql-workshop.git
cd mysql-workshop

# 一鍵建立並自動完成 5 台 Rocky Linux 10.3 VM 部署與叢集驗證
vagrant up
```

> **自訂 Rocky Linux 10.3 官方映像檔或資源規格（選用）：**
> 預設使用 `bento/rockylinux-10` 並於部署時自動將套件升級至 Rocky Linux 10.3。若想直接指定 Rocky Linux 官方釋出的 VirtualBox Box URL 或調整記憶體大小，可搭配環境變數：
> ```bash
> ROCKY_BOX="rockylinux-10.3" \
> ROCKY_BOX_URL="https://dl.rockylinux.org/pub/rocky/10/images/x86_64/Rocky-10-Vagrant-Vbox.latest.x86_64.vagrant.virtualbox.box" \
> DB_MEMORY=2048 vagrant up
> ```

當 `lb2` 完成部署時，終端機會自動執行 `scripts/verify-cluster.sh` 驗證寫入、跨節點同步與讀取負載平衡。你也可以隨時手動執行驗證：

```bash
vagrant ssh lb1 -c "/vagrant/scripts/verify-cluster.sh"
```

### 從本機端（Host）連線提醒（MariaDB 11.4+ / 11.8 TLS 預設行為）
MariaDB 11.4+ / 11.8 預設啟用 Zero-Configuration TLS 並強制驗證伺服器憑證。由於各節點使用自動產生的自簽憑證（叢集內部 VM 已設定 `/etc/my.cnf.d/61-client-tls.cnf`），若從**本機端**使用新版 `mariadb` CLI 連線至 VIP，請加上 `--skip-ssl-verify-server-cert`：

```bash
# 寫入端點 (:3306)
mariadb -h 192.168.56.100 -P 3306 -u admin -pchangeit --skip-ssl-verify-server-cert

# 讀取負載平衡端點 (:3307)
mariadb -h 192.168.56.100 -P 3307 -u admin -pchangeit --skip-ssl-verify-server-cert -e "SELECT @@hostname;"
```

---

## 高可用故障轉移實作練習 (Failover Labs)

### 練習 1：負載平衡層故障轉移（Keepalived VIP Failover）
1. 查看目前 VIP (`192.168.56.100`) 綁定在 `lb1`：
   ```bash
   vagrant ssh lb1 -c "ip -4 addr show | grep 192.168.56.100"
   ```
2. 模擬 `lb1` 上的 HAProxy 異常停止：
   ```bash
   vagrant ssh lb1 -c "sudo systemctl stop haproxy"
   ```
3. Keepalived 的 `vrrp_track_process` 會在 1 秒內將 `lb1` 優先權扣減 20（`101 -> 81`），由 `lb2`（優先權 `100`）接手 VIP：
   ```bash
   vagrant ssh lb2 -c "ip -4 addr show | grep 192.168.56.100"
   vagrant ssh lb2 -c "/vagrant/scripts/verify-cluster.sh"
   ```
4. 恢復 `lb1` 上的 HAProxy，VIP 將自動切回 `lb1`：
   ```bash
   vagrant ssh lb1 -c "sudo systemctl start haproxy"
   ```

### 練習 2：資料庫寫入主節點故障轉移（Galera Writer Failover）
1. 確認目前 `:3306` 寫入流量指向 `node0`：
   ```bash
   vagrant ssh lb1 -c "mariadb -h 192.168.56.100 -P 3306 -u admin -pchangeit -e 'SELECT @@hostname;'"
   ```
2. 將 `node0` 設為唯讀維護模式（或停止 `mariadb` 服務）：
   ```bash
   vagrant ssh node0 -c "sudo mariadb -e 'SET GLOBAL read_only = ON;'"
   ```
3. `node0` 的 `/health/write` 會立刻回傳 `HTTP 503`，HAProxy 自動切斷既有寫入連線並將 `:3306` 切換至 `node1`（同時 `node0` 仍可繼續服務 `:3307` 讀取流量）：
   ```bash
   vagrant ssh lb1 -c "mariadb -h 192.168.56.100 -P 3306 -u admin -pchangeit -e 'SELECT @@hostname;'"
   ```
4. 解除 `node0` 唯讀狀態即可恢復：
   ```bash
   vagrant ssh node0 -c "sudo mariadb -e 'SET GLOBAL read_only = OFF;'"
   ```

---

## 整座叢集關機後的冷啟動步驟 (Full Cluster Cold Restart)

若執行過 `vagrant halt` 將 3 台資料庫節點全部關機，重新執行 `vagrant up` 後，為防止腦裂（Split-Brain），Galera 預設不會自動選主啟動。請在最後關機的節點（或檢查 `/var/lib/mysql/grastate.dat` 中 `safe_to_bootstrap: 1` 的節點）手動引導叢集：

```bash
# 1. 在最後停機的節點（通常為 node2 或 safe_to_bootstrap: 1 的節點）引導叢集
vagrant ssh node0 -c "sudo sed -i 's/safe_to_bootstrap: 0/safe_to_bootstrap: 1/' /var/lib/mysql/grastate.dat && sudo galera_new_cluster"

# 2. 依序啟動其餘資料庫節點
vagrant ssh node1 -c "sudo systemctl start mariadb"
vagrant ssh node2 -c "sudo systemctl start mariadb"
```

---

## 專案目錄結構

```text
mysql-workshop/
├── Vagrantfile                        # 5 節點 Rocky Linux 10.3 叢集拓樸定義
├── config/
│   ├── MariaDB.repo                   # MariaDB 11.8 LTS 官方 EL10 套件庫
│   ├── galera.cnf.tpl                 # MariaDB 11.8 + Galera 4 最佳化設定樣板
│   ├── galera-healthcheck.py          # Port 9200 讀寫狀態 HTTP 健康檢查服務
│   ├── galera-healthcheck.service     # systemd 服務單元檔（最小權限 galera_hc 帳號）
│   ├── haproxy.cfg                    # HAProxy 3.0 讀寫分離與 Prometheus 監控設定
│   └── keepalived.conf.tpl            # Keepalived Unicast VRRP + 程序追蹤樣板
├── provision/
│   ├── common.sh                      # Rocky Linux 10.3 系統更新、/etc/hosts、NTP 與防火牆
│   ├── setup-db.sh                    # MariaDB Galera 自動引導、加入叢集與 SELinux 設定
│   └── setup-lb.sh                    # HAProxy + Keepalived 自動網卡偵測與部署
└── scripts/
    └── verify-cluster.sh              # 一鍵驗證健康檢查、VIP 寫入與讀取負載平衡
```

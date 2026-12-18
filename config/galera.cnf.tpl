# Managed by Vagrant provisioning - MariaDB 11.8 LTS + Galera 4
# Deployed to: /etc/my.cnf.d/60-galera.cnf

[server]

[mysqld]
# Character set & identifier rules
character-set-server           = utf8mb4
collation-server               = utf8mb4_uca1400_ai_ci
lower_case_table_names         = 1
skip-name-resolve              = ON

# Network & connection limits
bind-address                   = 0.0.0.0
max_connections                = 300

# Mandatory InnoDB settings for Galera replication
default_storage_engine         = InnoDB
binlog_format                  = ROW
innodb_autoinc_lock_mode       = 2
innodb_doublewrite             = 1

# Workshop VM tuning (1 GB RAM per DB node)
innodb_buffer_pool_size        = 384M
innodb_log_file_size           = 128M
innodb_flush_log_at_trx_commit = 2

[galera]
wsrep_on                       = ON
wsrep_provider                 = /usr/lib64/galera-4/libgalera_smm.so
wsrep_cluster_name             = "MariaDB_Galera_Cluster"
wsrep_cluster_address          = "gcomm://__CLUSTER_IPS__"
wsrep_node_name                = "__NODE_NAME__"
wsrep_node_address             = "__NODE_IP__"

# Non-blocking State Snapshot Transfer via MariaDB Backup.
# Note: MariaDB 11.6+ / 11.8 LTS automatically creates & drops ephemeral SST accounts
# when wsrep_sst_auth is omitted, avoiding plaintext credentials in config files.
wsrep_sst_method               = mariabackup
wsrep_slave_threads            = 4
wsrep_provider_options         = "gcache.size=128M; gcache.recover=yes"

[sst]
# Disable SST TLS verification on isolated private lab LAN (enable VERIFY_CA with shared CA in production)
ssl-mode                       = DISABLED

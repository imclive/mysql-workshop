# -*- mode: ruby -*-
# vi: set ft=ruby :

Vagrant.require_version ">= 2.3.0"

# Rocky Linux 10 stream box (provisioner upgrades packages to Rocky Linux 10.3).
# Override via environment variables if using an official or local Rocky 10.3 box:
#   ROCKY_BOX=rockylinux-10.3 ROCKY_BOX_URL=https://dl.rockylinux.org/pub/rocky/10/images/x86_64/Rocky-10-Vagrant-Vbox.latest.x86_64.vagrant.virtualbox.box vagrant up
ROCKY_BOX     = ENV.fetch("ROCKY_BOX", "bento/rockylinux-10")
ROCKY_BOX_URL = ENV["ROCKY_BOX_URL"]

DB_MEMORY     = ENV.fetch("DB_MEMORY", "1024").to_i
DB_CPUS       = ENV.fetch("DB_CPUS", "2").to_i
LB_MEMORY     = ENV.fetch("LB_MEMORY", "512").to_i
LB_CPUS       = ENV.fetch("LB_CPUS", "1").to_i

VIP_ADDRESS   = "192.168.56.100"

# Provision DB nodes first so Galera cluster is online before HAProxy starts checks
DB_NODES = [
  { name: "node0", ip: "192.168.56.10", role: "bootstrap" },
  { name: "node1", ip: "192.168.56.11", role: "join"      },
  { name: "node2", ip: "192.168.56.12", role: "join"      }
]

LB_NODES = [
  {
    name: "lb1",
    ip: "192.168.56.15",
    peer_ip: "192.168.56.16",
    state: "MASTER",
    priority: 101,
    primary: true,
    stats_host_port: 8404,
    forward_mysql_ports: true,
    verify_cluster: "0"
  },
  {
    name: "lb2",
    ip: "192.168.56.16",
    peer_ip: "192.168.56.15",
    state: "BACKUP",
    priority: 100,
    primary: false,
    stats_host_port: 8405,
    forward_mysql_ports: false,
    verify_cluster: "1"
  }
]

CLUSTER_IPS = DB_NODES.map { |n| n[:ip] }.join(",")

Vagrant.configure("2") do |config|
  config.vm.box = ROCKY_BOX
  config.vm.box_url = ROCKY_BOX_URL if ROCKY_BOX_URL && !ROCKY_BOX_URL.empty?

  # 1. MariaDB 11.8 LTS + Galera 4 Database Nodes
  DB_NODES.each do |opts|
    config.vm.define opts[:name] do |node|
      node.vm.hostname = opts[:name]
      node.vm.network "private_network", ip: opts[:ip]

      node.vm.provider "virtualbox" do |vb|
        vb.name   = "mysql-workshop-#{opts[:name]}"
        vb.memory = DB_MEMORY
        vb.cpus   = DB_CPUS
        vb.customize ["modifyvm", :id, "--natdnshostresolver1", "on"]
      end

      node.vm.provider "libvirt" do |lv|
        lv.memory = DB_MEMORY
        lv.cpus   = DB_CPUS
      end

      node.vm.provision "shell",
        name: "common-rocky-10.3",
        path: "provision/common.sh",
        binary: true

      node.vm.provision "shell",
        name: "setup-mariadb-galera",
        path: "provision/setup-db.sh",
        binary: true,
        env: {
          "NODE_NAME"   => opts[:name],
          "NODE_IP"     => opts[:ip],
          "NODE_ROLE"   => opts[:role],
          "CLUSTER_IPS" => CLUSTER_IPS
        }
    end
  end

  # 2. HAProxy 3.0 + Keepalived High-Availability Load Balancers
  LB_NODES.each do |opts|
    config.vm.define opts[:name], primary: opts[:primary] do |node|
      node.vm.hostname = opts[:name]
      node.vm.network "private_network", ip: opts[:ip]

      # Forward HAProxy stats dashboard (http://localhost:8404/stats & :8405/stats)
      node.vm.network "forwarded_port",
        guest: 8404,
        host: opts[:stats_host_port],
        auto_correct: true

      if opts[:forward_mysql_ports]
        # Host convenience ports (connect directly to VIP 192.168.56.100 for true HA failover)
        node.vm.network "forwarded_port", guest: 3306, host: 13306, auto_correct: true
        node.vm.network "forwarded_port", guest: 3307, host: 13307, auto_correct: true
      end

      node.vm.provider "virtualbox" do |vb|
        vb.name   = "mysql-workshop-#{opts[:name]}"
        vb.memory = LB_MEMORY
        vb.cpus   = LB_CPUS
        vb.customize ["modifyvm", :id, "--natdnshostresolver1", "on"]
      end

      node.vm.provider "libvirt" do |lv|
        lv.memory = LB_MEMORY
        lv.cpus   = LB_CPUS
      end

      node.vm.provision "shell",
        name: "common-rocky-10.3",
        path: "provision/common.sh",
        binary: true

      node.vm.provision "shell",
        name: "setup-haproxy-keepalived",
        path: "provision/setup-lb.sh",
        binary: true,
        env: {
          "NODE_NAME"      => opts[:name],
          "NODE_IP"        => opts[:ip],
          "PEER_IP"        => opts[:peer_ip],
          "VRRP_STATE"     => opts[:state],
          "VRRP_PRIORITY"  => opts[:priority].to_s,
          "VIP_ADDRESS"    => VIP_ADDRESS,
          "VERIFY_CLUSTER" => opts[:verify_cluster]
        }
    end
  end
end

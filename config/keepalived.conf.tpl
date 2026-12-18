# Managed by Vagrant provisioning - Keepalived VRRP Configuration
# Deployed to: /etc/keepalived/keepalived.conf

global_defs {
    router_id __NODE_NAME__
}

# Native kernel process tracking (zero script fork overhead)
vrrp_track_process track_haproxy {
    process haproxy
    weight  -20
    delay   1
}

vrrp_instance GALERA_VIP {
    state             __VRRP_STATE__
    interface         __VRRP_IFACE__
    virtual_router_id 42
    priority          __VRRP_PRIORITY__
    advert_int        1

    # Unicast VRRP avoids multicast filtering issues on VirtualBox / Libvirt / Cloud networks
    unicast_src_ip    __NODE_IP__
    unicast_peer {
        __PEER_IP__
    }

    authentication {
        auth_type PASS
        auth_pass qwer1234
    }

    virtual_ipaddress {
        __VIP_ADDRESS__/24 dev __VRRP_IFACE__
    }

    track_process {
        track_haproxy
    }
}

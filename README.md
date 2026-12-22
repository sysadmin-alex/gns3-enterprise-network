# Enterprise EVE-NG Lab | Highly Available Alpine Firewalls, MikroTik CHR & Prometheus/Grafana Monitoring

A small enterprise-style network built in **EVE-NG** to practice routing, segmented networks, firewall high availability, and centralized monitoring with Prometheus and Grafana. The goal is to model a headquarters site with redundant firewalls and a DMZ behind an ISP router, rather than just connecting a few routers and calling it a day.

**Highlights**

- **Redundant firewalls:** two Alpine nodes with Keepalived VRRP virtual IPs on WAN, LAN and DMZ
- **Default-deny filtering:** `nftables` drops inbound and forwarded traffic unless a rule allows it
- **Centralized monitoring:** Prometheus and Grafana on `dc1`, with `node_exporter` on `fw1`, `fw2`, `web1`, `web2` and HAProxy
- **Load-balanced DMZ:** HAProxy in front of two web servers
- **Routing and segmentation:** a MikroTik CHR ISP router with static routes, DHCP and NAT

This is an ongoing project. I started it in GNS3 with VMware, ran into adapter and stability problems, and moved it to EVE-NG Community Edition, converting the VM disks from `vmdk` to `qcow2`.

## See it in action

**Firewall failover:** I shut down `fw1`, watch `fw2` take over, then boot `fw1` again. The Keepalived logs show the transition from `BACKUP` to `MASTER` and back.

<img width="800" height="408" alt="VRRP_HA" src="https://github.com/user-attachments/assets/8fa11f20-f032-430c-8c28-1af22a2f1029" />

**Current topology:**

<img width="817" height="900" alt="topology" src="https://github.com/user-attachments/assets/36fb4c28-6bc8-4a13-9d47-788d1d23a39a" />

**Grafana Screenshot of fw1:**

<img width="1751" height="781" alt="node_exporter" src="https://github.com/user-attachments/assets/5507f829-7485-4a6a-a26e-af2ba3d98346" />

**HAProxy + Web1 + Web2:**

<img width="1142" height="915" alt="web_server_ha_proxy" src="https://github.com/user-attachments/assets/6b19258f-4f3f-4a7a-8485-10f1a0b38cd6" />

## Progress

### Network and firewalls

- [x] **MikroTik CHR ISP router:** uplink, DHCP, NAT and static routes to HQ
- [x] **Alpine firewall pair (`fw1` / `fw2`):** Keepalived VRRP gateways, `nftables` policies and dnsmasq DHCP
- [x] **HQ LAN and DMZ segments:** virtual networks and endpoints attached
- [x] **DMZ web workloads:** HAProxy in front of `web1` and `web2`
- [ ] **Hardening:** restrict SSH to trusted sources and narrow the `10.10.30.0/24` rules
- [ ] **Validation:** publish routing, policy, failover and security test results

### `dc1` (Rocky Linux 10.3)

- [x] **Prometheus:** scraping `node_exporter` on the firewalls, web servers and HAProxy
- [x] **Grafana:** metrics visualization
- [ ] **LLDAP:** centralized identities
- [ ] **SSSD:** Linux authentication against LLDAP, with documented login tests
- [ ] **chrony:** time synchronization
- [ ] **SSH hardening**
- [ ] **fail2ban**

<!-- Copy a line below into the list above and fill it in:
- [ ] **Name:** what it does
- [ ] **Name:** what it does
- [ ] **Name:** what it does
-->

## Architecture

```text
                  VMware Cloud / Uplink
                           |
                 ISP CHR (ether1 DHCP) --- ether2: 10.10.30.0/24
                           |
                   203.0.113.0/29 (ether3)
                  HQ WAN segment (VIP .4)
                    /             \
              fw1 (Alpine)    fw2 (Alpine)
                    \             /
                     \-- HA link -/
                      |         |
                   HQ LAN    HQ DMZ
                 10.10.10/24 10.10.20/24
                      |         |
                     dc1   HAProxy / web1 / web2
```

*Simplified logical view. In EVE-NG, both firewalls are connected to the relevant LAN and DMZ switching segments to provide a redundant path.*

### Address plan

| Network / device | Interface or address | Purpose |
| --- | --- | --- |
| ISP CHR uplink | `ether1`, DHCP client | VMware cloud / outside network |
| ISP client segment | `10.10.30.0/24` | ISP `10.10.30.1` (`ether2`), DHCP pool `.2` to `.254` |
| ISP ↔ HQ firewalls | `203.0.113.0/29` | ISP `203.0.113.1` (`ether3`); `fw1` `.2`; `fw2` `.3`; VIP `.4` |
| Firewall HA interconnect | `10.255.0.0/30` | Dedicated firewall-to-firewall segment |
| HQ LAN | `10.10.10.0/24` | Virtual gateway `.1`; `fw1` `.2`; `fw2` `.3`; `dc1` `.10` |
| HQ DMZ | `10.10.20.0/24` | Virtual gateway `.1`; HAProxy `.4`; `web1` `.5`; `web2` `.6` |

> `203.0.113.0/29` is a documentation-style address range used here inside the simulated lab, not a claim that the lab has public IPs.

## Firewall high availability: `fw1` and `fw2`

Both firewalls run **Alpine Linux**, **Keepalived** for VRRP-based gateway failover, **dnsmasq** for the LAN under sw-lan and **nftables** for packet filtering and NAT.

| Firewall NIC | Zone | What it connects to |
| --- | --- | --- |
| `eth0` | WAN | ISP transit, `203.0.113.0/29`, VIP `203.0.113.4` |
| `eth1` | HA | Dedicated peer interconnect, `10.255.0.0/30` |
| `eth2` | HQ LAN | `10.10.10.0/24`, VIP `10.10.10.1` |
| `eth3` | HQ DMZ | `10.10.20.0/24`, VIP `10.10.20.1` |

The goal is for clients to keep the **same default gateway** even when the active firewall goes down; Keepalived controls which node owns the floating gateway IP. Both firewalls need matching firewall/NAT policy for the standby node to forward traffic after takeover.

### Keepalived configuration

| Setting | `fw1` | `fw2` |
| --- | --- | --- |
| State | `MASTER` | `BACKUP` |
| Priority | `150` | `100` |

<details>
<summary><b>fw1 keepalived.conf</b> (fw2 differs only in <code>router_id</code>, <code>state</code> and <code>priority</code>)</summary>

```text
global_defs {
    router_id FW1
}

vrrp_instance WAN {
    state MASTER
    interface eth0
    virtual_router_id 51
    priority 150
    advert_int 1
    authentication {
        auth_type PASS
        auth_pass <redacted>
    }
    virtual_ipaddress {
        203.0.113.4/29
    }
}

vrrp_instance LAN {
    state MASTER
    interface eth2
    virtual_router_id 52
    priority 150
    advert_int 1
    authentication {
        auth_type PASS
        auth_pass <redacted>
    }
    virtual_ipaddress {
        10.10.10.1/24
    }
}

vrrp_instance DMZ {
    state MASTER
    interface eth3
    virtual_router_id 53
    priority 150
    advert_int 1
    authentication {
        auth_type PASS
        auth_pass <redacted>
    }
    virtual_ipaddress {
        10.10.20.1/24
    }
}
```

</details>

### nftables policy (identical on both nodes)

- **Default deny** on `input` and `forward`; established and related connections are accepted.
- LAN can reach the WAN and DMZ. DMZ can reach the WAN, but cannot open connections into the LAN.
- The ISP segment `10.10.30.0/24` can reach both LAN and DMZ.
- `node_exporter` (TCP 9100) on the firewalls only accepts `dc1` (`10.10.10.10`).
- LAN and DMZ traffic leaving `eth0` is source-NATed to the WAN VIP.

<details>
<summary><b>nft list ruleset</b></summary>

```text
table inet filter {
    chain input {
        type filter hook input priority filter; policy drop;
        iifname "eth2" udp dport 67 accept
        ip saddr 10.10.10.10 tcp dport 9100 accept
        ct state established,related accept
        iif "lo" accept
        ip protocol icmp accept
        ip6 nexthdr ipv6-icmp accept
        iifname "eth1" accept
        ip protocol 112 accept
        tcp dport 22 ct state new accept
    }

    chain forward {
        type filter hook forward priority filter; policy drop;
        ct state established,related accept
        iifname "eth2" ip saddr 10.10.10.0/24 oifname "eth0" accept
        iifname "eth3" ip saddr 10.10.20.0/24 oifname "eth0" accept
        iifname "eth2" ip saddr 10.10.10.0/24 oifname "eth3" ip daddr 10.10.20.0/24 accept
        iifname "eth0" ip saddr 10.10.30.0/24 oifname "eth2" ip daddr 10.10.10.0/24 accept
        iifname "eth0" ip saddr 10.10.30.0/24 oifname "eth3" ip daddr 10.10.20.0/24 accept
    }

    chain output {
        type filter hook output priority filter; policy accept;
    }
}
table ip nat {
    chain postrouting {
        type nat hook postrouting priority srcnat; policy accept;
        oifname "eth0" ip saddr { 10.10.10.0/24, 10.10.20.0/24 } snat to 203.0.113.4
    }
}
```

</details>

### Recorded failover test

1. On `fw2 (Backup State)`, follow the logs with `tail -f /var/log/messages`.
2. Power off `fw1` in EVE-NG.
3. Watch `fw2` become `MASTER` and check that the LAN Virtual IP `10.10.10.1` is present on the active node.
4. Turn `fw1` back on and observe the priority/preemption behavior. In my demo, `fw2` returns to `BACKUP`.

This demonstrates a **VRRP role change**, not proof of zero packet loss or uninterrupted application sessions.

## MikroTik routing

### ISP CHR

Static routes send HQ LAN and DMZ traffic to the firewall VIP (`203.0.113.4`), so return traffic follows whichever firewall is active.

<details>
<summary><b>ISP router configuration</b></summary>

```routeros
/interface ethernet
set [ find default-name=ether1 ] disable-running-check=no
set [ find default-name=ether2 ] disable-running-check=no
set [ find default-name=ether3 ] disable-running-check=no
set [ find default-name=ether4 ] disable-running-check=no
/ip pool
add name=dhcp_pool0 ranges=10.10.30.2-10.10.30.254
/ip dhcp-server
add address-pool=dhcp_pool0 interface=ether2 name=dhcp1
/ip address
add address=203.0.113.1/29 interface=ether3 network=203.0.113.0
add address=10.10.30.1/24 interface=ether2 network=10.10.30.0
/ip dhcp-client
add interface=ether1 name=client1
/ip dhcp-server network
add address=10.10.30.0/24 dns-server=1.1.1.1 gateway=10.10.30.1
/ip dns
set allow-remote-requests=yes servers=1.1.1.1
/ip firewall nat
add action=masquerade chain=srcnat out-interface=ether1
/ip route
add dst-address=10.10.10.0/24 gateway=203.0.113.4
add dst-address=10.10.20.0/24 gateway=203.0.113.4
```

</details>

## Monitoring on `dc1`

`dc1` (**Rocky Linux 10.3**, `10.10.10.10`) runs **Prometheus** and **Grafana**. Prometheus collects host metrics from `node_exporter` on each monitored VM, and Grafana visualizes them.

| Target | Address |
| --- | --- |
| HAProxy | `10.10.20.4:9100` |
| `web1` | `10.10.20.5:9100` |
| `web2` | `10.10.20.6:9100` |
| `fw1` | `10.10.10.2:9100` |
| `fw2` | `10.10.10.3:9100` |

<details>
<summary><b>prometheus.yml scrape jobs</b></summary>

```yaml
scrape_configs:
  - job_name: 'prometheus'
    scrape_interval: 5s
    scrape_timeout: 5s
    static_configs:
      - targets: ['localhost:9090']

  - job_name: HAProxy
    static_configs:
      - targets: ['10.10.20.4:9100']

  - job_name: web1
    static_configs:
      - targets: ['10.10.20.5:9100']

  - job_name: web2
    static_configs:
      - targets: ['10.10.20.6:9100']

  - job_name: fw1
    static_configs:
      - targets: ['10.10.10.2:9100']

  - job_name: fw2
    static_configs:
      - targets: ['10.10.10.3:9100']
```

</details>

## GNS3 + VMware lessons learned

In my experience EVE-NG Community was much more stable than GNS3. If you use GNS3 with VMware, these steps helped me:

1. Create several **host-only VMnet networks** in VMware's Virtual Network Editor, with VMware DHCP disabled for those lab segments. I set up roughly **6–7** of them to have enough separate networks to work with.
2. In each VM's VMware settings, use **Custom: Specific virtual network** and select the intended `VMnet*` for each network adapter.
3. Add the number of VMware network adapters the VM needs, then map each one carefully to the physical/virtual port shown in GNS3.
4. I disabled GNS3's option to override the VMware `.vmx` file for these VMs, because I wanted VMware's adapter mappings to stay under my control. This is a setup-specific workaround, not a universal requirement.
5. Keep a consistent interface map. The moment `eth1` or `ether2` lands on the wrong VMnet, troubleshooting becomes a mess.
6. For `dc1`, I kept the `vmxnet3` adapter configuration and VM disk/ISO references tidy to avoid creating another issue while cloning or editing the VM.

## What I Learned

This project gave me hands-on experience with:

- Core CCNA skills: addressing, static routing, NAT and DHCP
- High availability with Keepalived and VRRP
- Stateful firewall policies with nftables
- Monitoring Linux hosts with Prometheus, node_exporter and Grafana
- Troubleshooting routing, NAT and connectivity between segments
- Working with Alpine Linux and its networking tools

## References

- [MikroTik RouterOS NAT documentation](https://manual.mikrotik.com/docs/firewall-and-quality-of-service/firewall/nat/)
- [Keepalived configuration manual](https://www.keepalived.org/manpage.html)
- [NFTables GitHub Manual](https://github.com/armourinfosec/Linux-Administration-and-Server-Hardening/blob/main/Security-Firewall-and-Monitoring/nftables-Configuration-and-Management.md)
- [Alpine Linux Wiki](https://wiki.alpinelinux.org/wiki/Main_Page)
- [nftables wiki](https://wiki.nftables.org/)
- [Prometheus documentation](https://prometheus.io/docs/)
- [node_exporter](https://github.com/prometheus/node_exporter)
- [Grafana documentation](https://grafana.com/docs/)
- [HAProxy documentation](https://docs.haproxy.org/)
- [EVE-NG documentation](https://www.eve-ng.net/index.php/documentation/)
- [LLDAP](https://github.com/lldap/lldap)
- [SSSD](https://sssd.io/)

---

*This project was ported from GNS3 to EVE-NG Community Edition.*

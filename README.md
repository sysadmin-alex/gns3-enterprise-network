# Enterprise EVE-NG Lab | Highly Available Alpine Firewalls, MikroTik CHR & Prometheus/Grafana Monitoring

A small enterprise-style network built in **EVE-NG** to practice routing, segmented networks, firewall high availability, and centralized monitoring with Prometheus and Grafana. The goal is to model a headquarters site with redundant firewalls, a separate branch office, and a DMZ, rather than just connecting a few routers and calling it a day.

**Highlights**

- **Redundant firewalls:** two Alpine nodes with Keepalived VRRP virtual IPs on WAN, LAN and DMZ
- **Default-deny filtering:** `nftables` drops inbound and forwarded traffic unless a rule allows it
- **Centralized monitoring:** Prometheus and Grafana on `dc1`, with `node_exporter` on `fw1`, `fw2`, `web1`, `web2` and HAProxy
- **Load-balanced DMZ:** HAProxy in front of two web servers
- **Routing and segmentation:** MikroTik CHR routers, static routes, NAT and VLANs

I'm still building this project and learning Alpine Linux along the way. Most of the challenge so far has honestly been getting GNS3, VMware adapters, and the VM interfaces to cooperate. So I switched over to EVE-NG Community Edition and converted all vmdk files to qcow2.

## See it in action

**Firewall failover:** I shut down `fw1`, watch `fw2` take over, then boot `fw1` again. The Keepalived logs show the transition from `BACKUP` to `MASTER` and back.

<img width="800" height="408" alt="VRRP_HA" src="https://github.com/user-attachments/assets/8fa11f20-f032-430c-8c28-1af22a2f1029" />

**Current topology:**

<img width="817" height="900" alt="topology" src="https://github.com/user-attachments/assets/36fb4c28-6bc8-4a13-9d47-788d1d23a39a" />

**HAProxy + Web1 + Web2:**

<img width="1142" height="915" alt="web_server_ha_proxy" src="https://github.com/user-attachments/assets/6b19258f-4f3f-4a7a-8485-10f1a0b38cd6" />

## Progress

- [x] **MikroTik CHR central router:** cloud facing uplink
- [x] **Alpine firewall pair (`fw1` / `fw2`):** Keepalived VRRP virtual gateways and `nftables` policies (and dnsmasq for DHCP)
- [x] **HQ LAN and DMZ segments:** virtual networks and endpoints attached
- [x] **`dc1` (Rocky Linux 10.3):** Prometheus and Grafana, scraping `node_exporter` on the firewalls, web servers and HAProxy
- [x] **DMZ web workloads:** finish and document web applications and access rules
- [ ] **Identity walkthrough:** document user login tests and what is authenticated against LLDAP
- [ ] **Validation:** publish routing, policy, failover, and security test results

## Architecture

```text
                        VMware Cloud / Uplink
                                 |
                       ISP CHR (ether1 DHCP) --- ether2: 10.10.30.0/24
                        /                \
         172.16.1.0/30 /                  \ 203.0.113.0/29 (ether3)
                       /                    \
          Branch CHR                    HQ WAN segment (VIP .4)
          172.16.1.2                   /             \
              |                 fw1 (Alpine)    fw2 (Alpine)
       Trunk on ether2               \             /
          /       \                   \-- HA link --/
      VLAN 10    VLAN 20                |         |
     Users       Mgmt                 HQ LAN    HQ DMZ
 192.168.10/24 192.168.20/24     10.10.10/24 10.10.20/24
                                   |             |
                                  dc1     HAProxy / web1 / web2
```

*Simplified logical view. In EVE-NG, both firewalls are connected to the relevant LAN and DMZ switching segments to provide a redundant path.*

### Address plan

| Network / device | Interface or address | Purpose |
| --- | --- | --- |
| ISP CHR uplink | `ether1`, DHCP client | VMware cloud / outside network |
| ISP client segment | `10.10.30.0/24` | ISP `10.10.30.1` (`ether2`), DHCP pool `.2` to `.254` |
| ISP ↔ Branch | `172.16.1.0/30` | ISP `172.16.1.1`; branch `172.16.1.2` (`ether1`) |
| ISP ↔ HQ firewalls | `203.0.113.0/29` | ISP `203.0.113.1` (`ether3`); `fw1` `.2`; `fw2` `.3`; VIP `.4` |
| Firewall HA interconnect | `10.255.0.0/30` | Dedicated firewall-to-firewall segment |
| HQ LAN | `10.10.10.0/24` | Virtual gateway `.1`; `fw1` `.2`; `fw2` `.3`; `dc1` `.10` |
| HQ DMZ | `10.10.20.0/24` | Virtual gateway `.1`; HAProxy `.4`; `web1` `.5`; `web2` `.6` |
| Branch VLAN 10 | `192.168.10.0/24` | Branch gateway `192.168.10.1` |
| Branch VLAN 20 | `192.168.20.0/24` | Branch gateway `192.168.20.1` |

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

## MikroTik routing and VLANs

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

### Branch CHR

- **`ether1`:** `172.16.1.2/30`, connected to the ISP CHR at `172.16.1.1`.
- **`ether2`:** tagged VLAN trunk to the branch switch.
- **DHCP:** both scopes advertise their respective gateways and `1.1.1.1` as DNS.
- **Default route:** `0.0.0.0/0` via `192.168.99.x`.
- **NAT:** a masquerade rule is configured for traffic leaving `ether1`.

The exported configuration shows VLAN 10 and VLAN 20 on the same physical trunk, with the switch attaching client ports to the appropriate VLAN.

<img width="695" height="487" alt="export_branch_router" src="https://github.com/user-attachments/assets/388df4a0-3940-44ac-a49a-cc33b1528dde" />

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

## Planned services on `dc1`

Instead of creating a separate VM for every service, I plan to consolidate a few more infrastructure and security services onto `dc1` to conserve host resources.

| Planned service | Purpose |
| --- | --- |
| LLDAP | Lightweight directory for centralized identities |
| SSSD | Linux identity and authentication integration |
| `chronyd` | Time synchronization |
| OpenSSH | Remote administration with hardened SSH settings |
| `fail2ban` | Respond to repeated suspicious login attempts |
| `/etc/hosts` | Static hostname mappings instead of running an internal DNS server |

**Status:** Planned. Once configured, I'll document the setup and actual login tests, including which machines use centralized identities.

## GNS3 + VMware lessons learned

For anyone who wants to lab I highly recommend EVE-NG Community over GNS3. GNS3 is very unstable and the vm's break all the time. Anyway these are a few things that helped on **GNS3 VMware Lab setup**:

1. Create several **host-only VMnet networks** in VMware's Virtual Network Editor, with VMware DHCP disabled for those lab segments. I set up roughly **6–7** of them to have enough separate networks to work with.
2. In each VM's VMware settings, use **Custom: Specific virtual network** and select the intended `VMnet*` for each network adapter.
3. Add the number of VMware network adapters the VM needs, then map each one carefully to the physical/virtual port shown in GNS3.
4. I disabled GNS3's option to override the VMware `.vmx` file for these VMs, because I wanted VMware's adapter mappings to stay under my control. This is a setup-specific workaround, not a universal requirement.
5. Keep a consistent interface map. The moment `eth1` or `ether2` lands on the wrong VMnet, troubleshooting becomes a mess.
6. For `dc1`, I kept the `vmxnet3` adapter configuration and VM disk/ISO references tidy to avoid creating another issue while cloning or editing the VM.

## What I Learned

This project gave me hands-on experience with:

- Common CCNA Skills
- Configuring high availability using Keepalived and VRRP.
- Building stateful firewall policies using nftables.
- Understanding failover behavior and virtual IP ownership.
- Monitoring Linux hosts with Prometheus, node_exporter and Grafana.
- Configuring MikroTik inter-site routing and VLAN segmentation.
- Setting up DHCP servers for multiple VLANs.
- Troubleshooting routing, NAT, and connectivity between networks.
- Integrating VMware Workstation VMs into GNS3.
- Working with Alpine Linux and its networking tools.

## References

- [MikroTik RouterOS NAT documentation](https://manual.mikrotik.com/docs/firewall-and-quality-of-service/firewall/nat/)
- [Keepalived configuration manual](https://www.keepalived.org/manpage.html)
- [NFTables GitHub Manual](https://github.com/armourinfosec/Linux-Administration-and-Server-Hardening/blob/main/Security-Firewall-and-Monitoring/nftables-Configuration-and-Management.md)
- [Alpine Linux Wiki](https://wiki.alpinelinux.org/wiki/Main_Page)

---

*This project was ported from GNS3 to EVE-NG Community Edition.*
*No AI Tools were hurt in the making of this network*

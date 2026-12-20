# Enterprise GNS3 Lab | Alpine Firewall HA, MikroTik Branch & Central Identity

A small enterprise-style network built in **GNS3 and VMware Workstation** to practice routing, segmented networks, firewall high availability, and centralized Linux services. The goal is to model a headquarters site with redundant firewalls, a separate branch office, and a DMZ, rather than just connecting a few routers and calling it a day.

I'm still building this project and learning Alpine Linux along the way. Most of the challenge so far has honestly been getting GNS3, VMware adapters, and the VM interfaces to cooperate.

## See it in action

**Firewall failover:** I shut down `fw1`, watch `fw2` take over, then boot `fw1` again. The Keepalived logs show the transition from `BACKUP` to `MASTER` and back.

<img width="800" height="450" alt="high_availability" src="https://github.com/user-attachments/assets/2cf0a096-7b7b-4537-8e7c-66a71bab172a" />

**Current GNS3 topology:**

<img width="753" height="607" alt="image" src="https://github.com/user-attachments/assets/c68d93cd-541f-4ede-aea8-178870a32261" />

## Progress

- [x] **MikroTik ISP router:** cloud-facing uplink, HQ-facing transit, and branch-facing transit
- [x] **MikroTik branch router:** VLAN 10 and VLAN 20, DHCP pools, gateways, default route, and NAT
- [x] **Alpine firewall pair (`fw1` / `fw2`):** Keepalived VRRP virtual gateways and `nftables` policies
- [x] **HQ LAN and DMZ segments:** virtual networks and endpoints attached
- [ ] **`dc1` (Rocky Linux 10.3):** LLDAP, SSSD, `chronyd`, SSH hardening, and `fail2ban`
- [ ] **DMZ web workloads:** finish and document web applications and access rules
- [ ] **Identity walkthrough:** document user login tests and what is authenticated against LLDAP
- [ ] **Validation:** publish routing, policy, failover, and security test results

## Architecture

The ISP CHR links the branch office to HQ and connects to the VMware cloud network. At HQ, two Alpine Linux firewalls have redundant connections to the WAN, LAN, and DMZ networks. The branch router provides separate user and management VLANs.

```text
                        VMware Cloud / Uplink
                                 |
                       ISP CHR (ether1 DHCP)
                        /                \
         172.16.1.0/30 /                  \ 203.0.113.0/29
                       /                    \
          Branch CHR                    HQ WAN segment
          172.16.1.2                   /             \
              |                 fw1 (Alpine)    fw2 (Alpine)
       Trunk on ether2               \             /
          /       \                   \-- HA link --/
      VLAN 10    VLAN 20                |         |
     Users       Mgmt                 HQ LAN    HQ DMZ
 192.168.10/24 192.168.20/24     10.10.10/24 10.10.20/24
                                   |             |
                                  dc1         web1 / web2
```

*Simplified logical view. In GNS3, both firewalls are connected to the relevant LAN and DMZ switching segments to provide a redundant path.*

### Address plan

| Network / device | Interface or address | Purpose |
| --- | --- | --- |
| ISP CHR uplink | `ether1`, DHCP client | VMware cloud / outside network |
| ISP ↔ Branch | `172.16.1.0/30` | ISP `172.16.1.1` (`ether3`); branch `172.16.1.2` (`ether1`) |
| ISP ↔ HQ firewalls | `203.0.113.0/29` | ISP `203.0.113.1` (`ether2`); `fw1` `.2`; `fw2` `.3` |
| Firewall HA interconnect | `10.255.0.0/30` | Dedicated firewall-to-firewall segment |
| HQ LAN | `10.10.10.0/24` | Virtual gateway `10.10.10.1`; `dc1` and internal clients |
| HQ DMZ | `10.10.20.0/24` | Virtual gateway `10.10.20.1`; DMZ hosts |
| Branch VLAN 10 | `192.168.10.0/24` | Branch gateway `192.168.10.1` |
| Branch VLAN 20 | `192.168.20.0/24` | Branch gateway `192.168.20.1` |

> `203.0.113.0/29` is a documentation-style address range used here inside the simulated lab, not a claim that the lab has public IPs.

## Firewall high availability: `fw1` and `fw2`

Both firewalls run **Alpine Linux**, **Keepalived** for VRRP-based gateway failover, and **nftables** for packet filtering and NAT.

| Firewall NIC | Zone | What it connects to |
| --- | --- | --- |
| `eth0` | WAN | ISP transit, `203.0.113.0/29` |
| `eth1` | HA | Dedicated peer interconnect, `10.255.0.0/30` |
| `eth2` | HQ LAN | `10.10.10.0/24`, VIP `10.10.10.1` |
| `eth3` | HQ DMZ | `10.10.20.0/24`, VIP `10.10.20.1` |

The goal is for clients to keep the **same default gateway** even when the active firewall goes down; Keepalived controls which node owns the floating gateway IP. Both firewalls need matching firewall/NAT policy for the standby node to forward traffic after takeover.

**Important distinction:** VRRP moves virtual IPs; it does **not by itself synchronize existing connection-tracking/NAT state**. New connections may succeed after failover while established sessions can be interrupted. The dedicated peer cable does not imply session-state replication is already implemented.

### Recorded failover test

1. On `fw2`, follow the logs with `tail -f /var/log/messages`.
2. Power off `fw1` in GNS3.
3. Watch `fw2` become `MASTER` and check that the LAN VIP `10.10.10.1` is present on the active node.
4. Restart `fw1` and observe the priority/preemption behavior. In my demo, `fw2` returns to `BACKUP`.

A representative extract from the demo:

```text
Keepalived_vrrp[...]: (VI_LAN) Master received lower priority advert
Keepalived_vrrp[...]: (VI_LAN) Entering MASTER STATE
... fw1 comes back online ...
Keepalived_vrrp[...]: (VI_LAN) Master received higher priority advert
Keepalived_vrrp[...]: (VI_LAN) Entering BACKUP STATE
```

This demonstrates a **VRRP role change**, not proof of zero packet loss or uninterrupted application sessions.

## MikroTik routing and branch VLANs

The router details below are based on my RouterOS export screenshots, rather than a generic example configuration.

### Branch CHR

- **`ether1`:** `172.16.1.2/30`, connected to the ISP CHR at `172.16.1.1`.
- **`ether2`:** tagged VLAN trunk to the branch switch.
- **VLAN 10:** `192.168.10.1/24`, DHCP range `192.168.10.10-192.168.10.100`.
- **VLAN 20:** `192.168.20.1/24`, DHCP range `192.168.20.10-192.168.20.100`.
- **DHCP:** both scopes advertise their respective gateways and `1.1.1.1` as DNS.
- **Default route:** `0.0.0.0/0` via `172.16.1.1`.
- **NAT:** a masquerade rule is configured for traffic leaving `ether1`.

The exported configuration shows VLAN 10 and VLAN 20 on the same physical trunk, with the switch attaching client ports to the appropriate VLAN.

![Branch RouterOS configuration export](<img width="695" height="487" alt="export_branch_router" src="https://github.com/user-attachments/assets/388df4a0-3940-44ac-a49a-cc33b1528dde" />)

### ISP CHR

- **`ether1`:** DHCP client on the upstream/cloud-facing connection.
- **`ether2`:** `203.0.113.1/29`, HQ firewall transit.
- **`ether3`:** `172.16.1.1/30`, branch transit.
- **DNS:** the export lists `1.1.1.1` and `8.8.8.8`, with remote requests enabled.
- **NAT:** source masquerading on the cloud-facing interface is configured in the export.

![ISP RouterOS configuration export](<img width="636" height="244" alt="isp_router_export" src="https://github.com/user-attachments/assets/3fd68db6-8e9b-4530-8cdf-1c9a885516ac" />)

**Configuration caveat:** The ISP export currently contains a masquerade rule with `src-address=203.0.113.0/24`, although the HQ transit itself is `203.0.113.0/29`. That is broader than the actual HQ subnet. I would narrow that match to `/29` or adjust the NAT design after checking which networks should reach the cloud. Also, NAT configured at the branch can hide the original user VLAN source IPs from HQ, so routing and firewall testing should account for that.

**Another thing to verify:** The screenshots show the branch default route, but not the ISP's complete return-route table or the HQ firewalls' full routing tables. HQ-to-branch connectivity and the intended inter-site security policies should be validated separately.

## Central services on `dc1` (Coming Soon)

The next part of the lab is a **Rocky Linux 10.3** server named `dc1` on the HQ LAN. Instead of creating a separate VM for every service, I plan to consolidate a few infrastructure and security services onto one machine to conserve host resources.

| Planned service | Purpose |
| --- | --- |
| LLDAP | Lightweight directory for centralized identities |
| SSSD | Linux identity and authentication integration |
| `chronyd` | Time synchronization |
| OpenSSH | Remote administration with hardened SSH settings |
| `fail2ban` | Respond to repeated suspicious login attempts |
| `/etc/hosts` | Static hostname mappings instead of running an internal DNS server |

**Status:** Planned, not implemented or validated yet. Once configured, I'll document the setup and actual login tests, including which machines use centralized identities.

## DMZ (Coming Soon)

The HQ DMZ uses **`10.10.20.0/24`**, with `web1` and `web2` planned as isolated web-service hosts. The network segment is part of the topology, but **the web workloads and their firewall access rules are not finished yet**.

The plan is to deploy the services, allow only the specific traffic they need, and use `nftables` to control access between the DMZ, HQ LAN, and WAN. I'll add the application configurations and reachability/security tests once they're running.

## GNS3 + VMware lessons learned

Fair warning: getting the first version of this topology working in GNS3 took more troubleshooting than I expected. A few things that helped on **my VMware Workstation setup**:

1. Create several **host-only VMnet networks** in VMware's Virtual Network Editor, with VMware DHCP disabled for those lab segments. I set up roughly **6–7** of them to have enough separate networks to work with.
2. In each VM's VMware settings, use **Custom: Specific virtual network** and select the intended `VMnet*` for each network adapter.
3. Add the number of VMware network adapters the VM needs, then map each one carefully to the physical/virtual port shown in GNS3.
4. I disabled GNS3's option to override the VMware `.vmx` file for these VMs, because I wanted VMware's adapter mappings to stay under my control. This is a setup-specific workaround, not a universal requirement.
5. Keep a consistent interface map. The moment `eth1` or `ether2` lands on the wrong VMnet, troubleshooting becomes a mess.
6. For `dc1`, I kept the `vmxnet3` adapter configuration and VM disk/ISO references tidy to avoid creating another issue while cloning or editing the VM.

Alpine is still fairly new to me, and the firewall VMs can occasionally feel sluggish when the lab is busy. I treat slow console responses as something to investigate, not as proof that VRRP or routing is broken.

## Next steps

- Deploy and test the actual DMZ web services.
- Document login/authentication tests using LLDAP and SSSD.
- Capture before/after reachability tests during firewall failover, including LAN and DMZ gateways.
- Verify branch-to-HQ routes, NAT behavior, and the intended inter-VLAN restrictions.
- Publish sanitized `keepalived.conf`, `nftables`, and RouterOS exports so the topology is reproducible.

## What I Learned

This project gave me hands-on experience with:

- Configuring high availability using Keepalived and VRRP.
- Building stateful firewall policies using nftables.
- Understanding failover behavior and virtual IP ownership.
- Configuring MikroTik inter-site routing and VLAN segmentation.
- Setting up DHCP servers for multiple VLANs.
- Troubleshooting routing, NAT, and connectivity between networks.
- Integrating VMware Workstation VMs into GNS3.
- Working with Alpine Linux and its networking tools.

One of the biggest challenges was getting VMware and GNS3
to handle multiple network interfaces correctly.

It was frustrating at first, but troubleshooting those
issues taught me a lot about virtual networking.

## References

- [MikroTik RouterOS NAT documentation](https://manual.mikrotik.com/docs/firewall-and-quality-of-service/firewall/nat/)
- [Keepalived configuration manual](https://www.keepalived.org/manpage.html)

---

*This is a learning lab, not a production deployment. I'll keep updating it as I finish the services and record more real tests.*

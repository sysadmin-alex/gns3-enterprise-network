# ==========================================
# MIKROTIK CHR - BRANCH ROUTER
# ==========================================

/interface ethernet
set [ find default-name=ether1 ] disable-running-check=no
set [ find default-name=ether2 ] disable-running-check=no
set [ find default-name=ether3 ] disable-running-check=no
set [ find default-name=ether4 ] disable-running-check=no
set [ find default-name=ether5 ] disable-running-check=no
set [ find default-name=ether6 ] disable-running-check=no
set [ find default-name=ether7 ] disable-running-check=no
set [ find default-name=ether8 ] disable-running-check=no

/interface vlan
add interface=ether2 name=vlan10 vlan-id=10
add interface=ether2 name=vlan20 vlan-id=20

/ip pool
add name=vlan10pool ranges=192.168.10.10-192.168.10.100
add name=vlan20pool ranges=192.168.20.10-192.168.20.100

/ip dhcp-server
add address-pool=vlan10pool interface=vlan10 lease-time=12h name=dhcp-vlan10
add address-pool=vlan20pool interface=vlan20 lease-time=12h name=dhcp-vlan20

/ip address
add address=172.16.1.2/30 comment=branch-to-isp interface=ether1 network=172.16.1.0
add address=192.168.10.1/24 interface=vlan10 network=192.168.10.0
add address=192.168.20.1/24 interface=vlan20 network=192.168.20.0

/ip dhcp-server network
add address=192.168.10.0/24 dns-server=1.1.1.1 gateway=192.168.10.1
add address=192.168.20.0/24 dns-server=1.1.1.1 gateway=192.168.20.1

/ip firewall nat
add action=masquerade chain=srcnat out-interface=ether1

/ip route
add dst-address=0.0.0.0/0 gateway=172.16.1.1


# ==========================================
# MIKROTIK CHR - ISP ROUTER
# ==========================================

/interface ethernet
set [ find default-name=ether1 ] disable-running-check=no
set [ find default-name=ether2 ] disable-running-check=no
set [ find default-name=ether3 ] disable-running-check=no
set [ find default-name=ether4 ] disable-running-check=no

/ip address
add address=172.16.1.1/30 comment=isp-to-branch interface=ether3 network=172.16.1.0
add address=203.0.113.1/29 comment=isp-to-hq interface=ether2 network=203.0.113.0

/ip dhcp-client
add comment=cloud interface=ether1 name=client1

/ip dns
set allow-remote-requests=yes servers=1.1.1.1,8.8.8.8

/ip firewall nat
add action=masquerade chain=srcnat out-interface=ether1 src-address=203.0.113.0/24


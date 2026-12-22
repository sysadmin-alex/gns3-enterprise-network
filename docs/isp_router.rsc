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
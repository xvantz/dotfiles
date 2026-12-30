{...}: {
  networking = {
    hostName = "nixos";
    networkmanager = {
      enable = true;
      wifi.powersave = false;
      insertNameservers = ["127.0.0.1" "9.9.9.9" "1.1.1.1" "2606:4700:4700::1111" "2620:fe::fe"];
    };

    enableIPv6 = true;

    useDHCP = false;
    dhcpcd.enable = false;
    resolvconf.enable = false;

    firewall = {
      enable = true;
      # libvirt VMs: with networking.nftables.enable libvirt puts its rules in
      # its own table (ip libvirt_network) and they do NOT exempt traffic from
      # nixos-fw's input chain (policy drop). Guest DHCP (udp 67) and DNS to
      # virbr0 (udp 53) were dropped -> VM had 169.254.x.x. virbr0 is a local
      # bridge, trust it entirely.
      trustedInterfaces = [ "virbr0" ];
      allowedTCPPorts = [22 80 443 9000]; # 9000 = local test builds
      allowedUDPPorts = [];
      interfaces."tailscale0" = {
        allowedTCPPorts = [53];
        allowedUDPPorts = [53];
        # демо-стенды для телефона: http://100.95.144.120:<port>
        allowedTCPPortRanges = [
          {
            from = 3000;
            to = 3100;
          }
        ];
      };
    };

    nftables.enable = true;
    nftables.tables.mss-clamp = {
      family = "inet";
      content = ''
        chain prerouting {
          type filter hook prerouting priority -150; policy accept;
          tcp flags syn tcp option maxseg size set 1360
        }
        chain postrouting {
          type filter hook postrouting priority -150; policy accept;
          tcp flags syn tcp option maxseg size set 1360
        }
      '';
    };
  };

  boot.kernel.sysctl."net.ipv4.tcp_mtu_probing" = 1;
}

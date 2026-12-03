# LocalSend: share files with nearby devices. Receiving uses port 53317
# (TCP for transfers, UDP for multicast discovery), opened on the LAN and the
# tailnet only. Discovery does not cross the tailnet; add those peers by IP.
{
  flake.modules.nixos.localsend =
    { config, ... }:
    let
      port = 53317;
    in
    {
      programs.localsend = {
        enable = true;
        # The module opens the port on every interface; LAN and tailnet only below.
        openFirewall = false;
      };
      networking.firewall.interfaces.${config.my.network.lanInterface} = {
        allowedTCPPorts = [ port ];
        allowedUDPPorts = [ port ];
      };
      networking.firewall.interfaces.tailscale0 = {
        allowedTCPPorts = [ port ];
        allowedUDPPorts = [ port ];
      };
    };
}

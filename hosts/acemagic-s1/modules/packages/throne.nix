{ pkgs-unstable, lib, ... }:
{
  programs = {
    throne = {
      enable = true;
      tunMode.enable = false;
      package = pkgs-unstable.throne;
    };
  };
  security.wrappers."ThroneCore" = {
    source = "${pkgs-unstable.throne}/share/throne/ThroneCore";
    owner = "root";
    group = "root";
    capabilities = "cap_net_admin,cap_net_raw,cap_net_bind_service,cap_sys_ptrace,cap_dac_read_search+ep";
  };
}

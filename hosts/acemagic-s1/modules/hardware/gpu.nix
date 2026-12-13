{ pkgs, ... }:
{
  hardware.graphics = {
    enable = true;
    enable32Bit = true;
    extraPackages = with pkgs; [
      intel-media-driver # VAAPI decode/encode для Intel N100
      vpl-gpu-rt # Quick Sync Video
      intel-compute-runtime # OpenCL / Level Zero
      libvdpau-va-gl
    ];
  };

  environment.sessionVariables = {
    LIBVA_DRIVER_NAME = "iHD";
    NIXOS_OZONE_WL = "1";
  };

  environment.systemPackages = with pkgs; [
    libva-utils
    vulkan-tools
    intel-gpu-tools
    mesa-demos
  ];
}

{ pkgs, ... }:
{
  services.printing = {
    enable = true;
    drivers = with pkgs; [
      epson-escpr
      epson-escpr2
    ];
  };

  hardware.sane = {
    enable = true;
    extraBackends = [ pkgs.sane-airscan ];
  };

  hardware.printers = {
    ensurePrinters = [
      {
        name = "Epson_L4368";
        description = "Epson EcoTank L4368";
        location = "Home";
        deviceUri = "ipp://192.168.1.143:631/ipp/print";
        model = "epson-inkjet-printer-escpr2/Epson-L4360_Series-epson-escpr2-en.ppd";
        ppdOptions = {
          PageSize = "A4";
        };
      }
    ];
    ensureDefaultPrinter = "Epson_L4368";
  };

  environment.systemPackages = with pkgs; [
    kdePackages.skanpage
  ];
}

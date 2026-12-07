# IQUNIX MQ80 keyboard backlight colour over VIA (my.mq80Backlight).
#
# The MQ80 speaks VIA on USB interface 1 (raw HID, usage page 0xFF60).
# mq80-color sets the static effect (6) and the colour's hue at full
# saturation without saving to the keyboard, so unplugging restores the
# keyboard's own setting; the udev rule starts the user service again on
# replug, which re-applies the stored colour (~/.local/state/mq80/primary).
# A theme hook (for Noctalia, a user template with mq80-color as post_hook)
# keeps that colour in step with the desktop palette.
{
  flake.modules.nixos.mq80-backlight =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.mq80Backlight;
      mq80-color = pkgs.writers.writePython3Bin "mq80-color" { flakeIgnore = [ "E501" ]; } ''
        """mq80-color [#rrggbb]: set the MQ80 backlight colour over VIA.

        With a colour, store it; without one, re-apply the stored colour
        (~/.local/state/mq80/primary, written by Noctalia's template).
        Exits 0 when the keyboard is not connected.
        """
        import colorsys
        import os
        import select
        import sys

        DEV = "/dev/mq80-via"
        STATE = os.path.join(os.environ.get("XDG_STATE_HOME", os.path.expanduser("~/.local/state")), "mq80", "primary")


        def parse(text):
            h = text.strip().lstrip("#")
            if len(h) != 6:
                sys.exit(f"mq80-color: not a #rrggbb colour: {text.strip()!r}")
            return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


        def main():
            if len(sys.argv) > 1:
                rgb = parse(sys.argv[1])
                os.makedirs(os.path.dirname(STATE), exist_ok=True)
                with open(STATE, "w") as f:
                    f.write(sys.argv[1].strip() + "\n")
            elif os.path.exists(STATE):
                with open(STATE) as f:
                    rgb = parse(f.read())
            else:
                return
            if not os.path.exists(DEV):
                return
            h, _s, _v = colorsys.rgb_to_hsv(*rgb)
            # Hue only, always full saturation: palette primaries are pastel and
            # look washed out on the LEDs.
            hue, sat = round(h * 255) % 256, 255
            fd = os.open(DEV, os.O_RDWR)
            try:
                for cmd in ((0x07, 3, 2, 6), (0x07, 3, 4, hue, sat)):
                    os.write(fd, bytes([0]) + bytes(cmd) + bytes(32 - len(cmd)))
                    if select.select([fd], [], [], 1.0)[0]:
                        os.read(fd, 64)
            finally:
                os.close(fd)
            print(f"mq80-color: hue {hue} sat {sat}")


        main()
      '';
    in
    lib.mkIf cfg.enable {
      environment.systemPackages = [ mq80-color ];

      # VIA interface only (not the key interfaces): the session user gets
      # access, a stable name, and the user service on every plug-in. The
      # rule sorts before 73-seat-late.rules, which turns the uaccess tag
      # into an ACL; services.udev.extraRules (99-local.rules) is too late.
      services.udev.packages = [
        (pkgs.writeTextDir "lib/udev/rules.d/70-mq80-backlight.rules" ''
          SUBSYSTEM=="hidraw", IMPORT{builtin}="usb_id", ENV{ID_USB_VENDOR_ID}=="${cfg.vendorId}", ENV{ID_USB_MODEL_ID}=="${cfg.productId}", ENV{ID_USB_INTERFACE_NUM}=="01", TAG+="uaccess", TAG+="systemd", SYMLINK+="mq80-via", ENV{SYSTEMD_USER_WANTS}+="mq80-backlight.service"
        '')
      ];

      systemd.user.services.mq80-backlight = {
        description = "Apply the stored colour to the MQ80 backlight";
        serviceConfig = {
          Type = "oneshot";
          ExecStart = "${mq80-color}/bin/mq80-color";
        };
      };
    };
}

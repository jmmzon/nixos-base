# HyperHDR ambient lighting through PipeWire screen capture. The LED controller
# is WLED (my.ambilight.wledUrl) or a HyperSerialESP32 board on a USB serial port
# (my.ambilight.serial).
{
  flake.modules.nixos.ambilight =
    {
      config,
      lib,
      pkgs,
      ...
    }:
    let
      cfg = config.my.ambilight;
      serial = cfg.serial != null;
      hyperhdr = pkgs.callPackage ../packages/hyperhdr.nix { };
      hyperhdrPortalCheck = pkgs.writeShellScript "hyperhdr-portal-check" ''
        if ${pkgs.systemd}/bin/busctl --user get-property \
          org.freedesktop.portal.Desktop /org/freedesktop/portal/desktop \
          org.freedesktop.portal.ScreenCast version 2>/dev/null \
          | ${pkgs.gnugrep}/bin/grep -Eq '^u [1-9][0-9]*$'; then
          exit 0
        fi

        echo "ScreenCast portal unavailable; restarting portal services before retrying HyperHDR" >&2
        ${pkgs.systemd}/bin/systemctl --user --no-block restart \
          xdg-desktop-portal-gnome.service xdg-desktop-portal.service
        exit 1
      '';
      # Brightness: HyperHDR's output scale, so it works with either controller and
      # beside power-saver's dimming (WLED's brightness, the luminance gain). HyperHDR
      # forgets it at every restart, so the percentage is kept in a file.
      brightnessLib = ''
        brightness_file=''${XDG_STATE_HOME:-$HOME/.local/state}/ambilight/brightness
        hyperhdr_api=http://127.0.0.1:8090/json-rpc
        # 5-100; 100 (HyperHDR's own setting) unless the file holds something else.
        brightness() {
          local level=
          [ ! -r "$brightness_file" ] || read -r level <"$brightness_file" || true
          if [[ $level =~ ^[0-9]{1,3}$ ]] && ((10#$level >= 5 && 10#$level <= 100)); then
            echo "$((10#$level))"
          else
            echo 100
          fi
        }
        scale_output() {
          jq -nc --argjson level "$1" \
            '{command: "adjustment", tan: 1, adjustment: {scaleOutput: ($level / 100)}}' \
            | curl -sf -m 5 -X POST "$hyperhdr_api" -d @- | jq -e .success >/dev/null
        }
        # HyperHDR accepts an adjustment before its LED instance runs, without effect.
        scaled() {
          curl -sf -m 5 -X POST "$hyperhdr_api" -d '{"command":"serverinfo","tan":1}' \
            | jq -e --argjson level "$1" \
              '.info.adjustment[0].scaleOutput // 1 | (. * 100 | round) == $level' >/dev/null
        }
        # brightness_set N|+N|-N: prints the new level; saved only once HyperHDR took it.
        brightness_set() {
          [[ $1 =~ ^([+-]?)([0-9]{1,3})$ ]] \
            || { echo "usage: ambilight-toggle brightness [N|+N|-N]" >&2; return 2; }
          local sign=''${BASH_REMATCH[1]} level=$((10#''${BASH_REMATCH[2]}))
          exec 8>"$XDG_RUNTIME_DIR/ambilight-brightness.lock"
          flock -w 10 8
          case "$sign" in
          +) level=$(( $(brightness) + level )) ;;
          -) level=$(( $(brightness) - level )) ;;
        esac
          ((level >= 5)) || level=5
          ((level <= 100)) || level=100
          scale_output "$level" || { echo "HyperHDR does not answer" >&2; return 1; }
          mkdir -p "$(dirname "$brightness_file")"
          echo "$level" >"$brightness_file.new"
          mv "$brightness_file.new" "$brightness_file"
          echo "$level"
        }
      '';
      # After every HyperHDR start: the saved brightness again.
      restoreBrightness = pkgs.writeShellApplication {
        name = "ambilight-restore-brightness";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
          pkgs.util-linux
        ];
        excludeShellChecks = [ "SC2329" ];
        text = brightnessLib + ''
          level=$(brightness)
          [ "$level" != 100 ] || exit 0
          for _ in $(seq 30); do
            if scale_output "$level" && sleep 0.3 && scaled "$level"; then exit 0; fi
            sleep 1
          done
          echo "HyperHDR does not answer; could not restore the brightness" >&2
          exit 0
        '';
      };
      # HyperHDR does not save the LED output state and its WLED driver powers
      # the strip on at startup. The dashboard's "ambilight-off" leaves WLED with
      # lor=2, so reapply "off" after every HyperHDR start while that flag is set.
      hyperhdrRestoreOff = pkgs.writeShellScript "hyperhdr-restore-off" ''
        curl=${pkgs.curl}/bin/curl
        wled=${lib.escapeShellArg cfg.wledUrl}
        lor=$($curl -sf -m 3 "$wled/json/state" | ${pkgs.jq}/bin/jq -r .lor) || exit 0
        [ "$lor" = 0 ] && exit 0
        api=http://127.0.0.1:8090/json-rpc
        for _ in $(seq 30); do
          $curl -sf -m 2 -X POST "$api" -d '{"command":"serverinfo","tan":1}' >/dev/null && break
          sleep 1
        done
        $curl -sf -m 5 -X POST "$api" \
          -d '{"command":"componentstate","componentstate":{"component":"LEDDEVICE","state":false},"tan":1}' >/dev/null
        sleep 1
        $curl -sf -m 3 -X POST -H 'Content-Type: application/json' "$wled/json/state" \
          -d '{"on":false,"live":false,"lor":2}' >/dev/null
        echo "Ambilight was off (WLED lor=$lor); kept HyperHDR LEDs and WLED off"
        exit 0
      '';
      # `ambilight-toggle on|off|toggle|status|brightness`: the dashboard's
      # ambilight buttons as a command, for the Noctalia bar button
      # (janzon/toggles). Same steps as the dashboard; capture keeps running
      # while off.
      ambilightToggle = pkgs.writeShellApplication {
        name = "ambilight-toggle";
        runtimeInputs = [
          pkgs.coreutils
          pkgs.curl
          pkgs.jq
          pkgs.util-linux
        ];
        excludeShellChecks = [ "SC2329" ];
        text = brightnessLib + ''
          wled=${lib.escapeShellArg cfg.wledUrl}
          api=http://127.0.0.1:8090/json-rpc

          state() {
            curl -sf -m 3 "$wled/json/state" \
              | jq -er 'if .on and .lor == 0 then "on" else "off" end'
          }
          wled_set() {
            curl -sf -m 5 -X POST -H 'Content-Type: application/json' "$wled/json/state" -d "$1" \
              | jq -e '.success' >/dev/null
          }
          leds() {
            curl -sf -m 5 -X POST "$api" \
              -d "{\"command\":\"componentstate\",\"componentstate\":{\"component\":\"LEDDEVICE\",\"state\":$1},\"tan\":1}" \
              | jq -e '.success' >/dev/null
          }

          cmd=''${1:-toggle}
          if [ "$cmd" = brightness ]; then
            if [ -n "''${2:-}" ]; then brightness_set "$2"; else brightness; fi
            exit
          fi
          if [ "$cmd" = status ]; then
            state
            exit
          fi

          exec 9>"''${XDG_RUNTIME_DIR:-/tmp}/ambilight-toggle.lock"
          flock -w 15 9
          if [ "$cmd" = toggle ]; then
            if [ "$(state)" = on ]; then cmd=off; else cmd=on; fi
          fi
          case "$cmd" in
            on)
              wled_set '{"lor":0,"on":true}' || { echo "WLED did not answer" >&2; exit 1; }
              # HyperHDR may be restarting: retry for about 10 s.
              for _ in $(seq 10); do
                leds true && exit 0
                sleep 1
              done
              echo "HyperHDR did not turn its LED output on" >&2
              exit 1
              ;;
            off)
              leds false || echo "HyperHDR did not answer; turning WLED off anyway" >&2
              wled_set '{"on":false,"live":false,"lor":2}' || { echo "WLED did not answer" >&2; exit 1; }
              ;;
            *)
              echo "usage: ambilight-toggle [on|off|toggle|status|brightness [N|+N|-N]]" >&2
              exit 2
              ;;
          esac
        '';
      };

      # Serial controller. "Off" is a file, as the board remembers nothing: it
      # outlives HyperHDR restarts, reboots and unplugging.
      serialLib = ''
        off=''${XDG_STATE_HOME:-$HOME/.local/state}/ambilight/off
        port=/dev/ambilight
        api=http://127.0.0.1:8090/json-rpc
        rpc() {
          curl -sf -m 5 -X POST "$api" -d "$1" | jq -e 'select(.success)'
        }
        leds() {
          rpc "{\"command\":\"componentstate\",\"componentstate\":{\"component\":\"LEDDEVICE\",\"state\":$1},\"tan\":1}" >/dev/null
        }
        # Prints true or false; fails while HyperHDR does not answer.
        lit() {
          rpc '{"command":"serverinfo","tan":1}' | jq -r '
            [.info.components[] | select(.name == "LEDDEVICE" or .name == "ALL") | .enabled]
            | length == 2 and all'
        }
        # Only when off: switching on again empties HyperHDR's smoothing, and a still
        # picture would send nothing until it changes.
        light() {
          local now
          now=$(lit) || return 1
          [ "$now" = true ] || leds true
        }
      '';
      serialApp =
        name: text:
        pkgs.writeShellApplication {
          inherit name;
          runtimeInputs = [
            pkgs.coreutils
            pkgs.curl
            pkgs.jq
            pkgs.systemd
            pkgs.util-linux
          ];
          # serialLib's helpers are shared; no script uses all of them.
          excludeShellChecks = [
            "SC2034"
            "SC2329"
          ];
          text = serialLib + text;
        };
      # The work of `ambilight-toggle on|off`, as ambilight-set@on|off.service:
      # the dashboard's service may not write to the home directory itself.
      serialSet = serialApp "ambilight-set" ''
        exec 9>"$XDG_RUNTIME_DIR/ambilight-set.lock"
        flock -w 30 9
        case "''${1:-}" in
          on)
            rm -f "$off"
            [ -e "$port" ] || { echo "The LED controller is not plugged in; the LEDs come on when it is." >&2; exit 1; }
            # HyperHDR may be restarting: retry for about 10 s.
            asked=
            for _ in $(seq 10); do
              if light; then asked=1; break; fi
              sleep 1
            done
            [ -n "$asked" ] || { echo "HyperHDR does not answer" >&2; exit 1; }
            for _ in $(seq 10); do
              [ "$(lit)" = true ] && exit 0
              sleep 1
            done
            echo "HyperHDR did not turn its LED output on" >&2
            exit 1
            ;;
          off)
            mkdir -p "$(dirname "$off")"
            touch "$off"
            leds false && exit 0
            # Without HyperHDR the controller cuts the strip's power by itself.
            systemctl --user is-active --quiet hyperhdr.service || exit 0
            echo "HyperHDR did not answer" >&2
            exit 1
            ;;
          *)
            echo "usage: ambilight-set on|off" >&2
            exit 2
            ;;
        esac
      '';
      # After every HyperHDR start (which switches the LEDs on): off again.
      serialRestoreOff = serialApp "ambilight-restore-off" ''
        [ -e "$off" ] || exit 0
        for _ in $(seq 30); do
          if leds false; then
            echo "Ambilight was off; kept the LEDs off"
            exit 0
          fi
          sleep 1
        done
        echo "HyperHDR does not answer; could not keep the LEDs off" >&2
        exit 0
      '';
      # The controller was plugged in: HyperHDR retries only for a while.
      serialPlugged = serialApp "ambilight-plugged" ''
        [ -e "$off" ] && exit 0
        systemctl --user is-active --quiet hyperhdr.service || exit 0
        sleep 1
        for _ in $(seq 10); do
          light && exit 0
          sleep 1
        done
        echo "HyperHDR does not answer" >&2
        exit 1
      '';
      serialToggle = serialApp "ambilight-toggle" (
        brightnessLib
        + ''
          state() {
            local now
            now=$(lit) || { echo "HyperHDR does not answer" >&2; return 1; }
            if [ ! -e "$port" ]; then
              echo disconnected
            elif [ "$now" = true ] && [ ! -e "$off" ]; then
              echo on
            else
              echo off
            fi
          }

          cmd=''${1:-toggle}
          if [ "$cmd" = brightness ]; then
            if [ -n "''${2:-}" ]; then brightness_set "$2"; else brightness; fi
            exit
          fi
          if [ "$cmd" = toggle ]; then
            if [ "$(state)" = on ]; then cmd=off; else cmd=on; fi
          fi
          case "$cmd" in
            status) state ;;
            on | off)
              systemctl --user start "ambilight-set@$cmd.service" || {
                journalctl --user -u "ambilight-set@$cmd.service" -n 1 -o cat --no-pager >&2
                exit 1
              }
              ;;
            *)
              echo "usage: ambilight-toggle [on|off|toggle|status|brightness [N|+N|-N]]" >&2
              exit 2
              ;;
          esac
        ''
      );
      # In a 70- file: the uaccess tag is evaluated by 73-seat-late.rules, before
      # the 99-local.rules of services.udev.extraRules.
      serialRules = pkgs.writeTextDir "lib/udev/rules.d/70-ambilight-serial.rules" ''
        ACTION=="remove", GOTO="ambilight_serial_end"
        SUBSYSTEM!="tty", GOTO="ambilight_serial_end"
        SUBSYSTEMS=="usb", ATTRS{idVendor}=="${cfg.serial.vendorId}", ATTRS{idProduct}=="${cfg.serial.productId}", SYMLINK+="ambilight", TAG+="uaccess", TAG+="systemd", ENV{ID_MM_PORT_IGNORE}="1", ENV{SYSTEMD_USER_WANTS}+="ambilight-plugged.service"
        LABEL="ambilight_serial_end"
      '';
    in
    {
      config = lib.mkIf cfg.enable {
        environment.systemPackages =
          lib.optional (cfg.wledUrl != null) ambilightToggle ++ lib.optional serial serialToggle;

        services.udev.packages = lib.mkIf serial [ serialRules ];

        systemd.user.services.ambilight-plugged = lib.mkIf serial {
          description = "Turn the ambilight on again after its controller was plugged in";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = lib.getExe serialPlugged;
          };
        };
        systemd.user.services."ambilight-set@" = lib.mkIf serial {
          description = "Switch the ambilight %i";
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${lib.getExe serialSet} %i";
          };
        };

        systemd.user.services.hyperhdr = {
          description = "HyperHDR ambient lighting with PipeWire screen capture";
          after = [
            "graphical-session.target"
            "pipewire.service"
            "wireplumber.service"
            "xdg-desktop-portal.service"
            "xdg-desktop-portal-gnome.service"
          ];
          partOf = [ "graphical-session.target" ];
          wantedBy = [ "graphical-session.target" ];
          wants = [
            "pipewire.service"
            "wireplumber.service"
            "xdg-desktop-portal.service"
            "xdg-desktop-portal-gnome.service"
          ];
          serviceConfig = {
            ExecStartPre = hyperhdrPortalCheck;
            ExecStart = "${hyperhdr}/bin/hyperhdr --pipewire --desktop";
            ExecStartPost =
              lib.optional serial (lib.getExe serialRestoreOff)
              ++ lib.optional (cfg.wledUrl != null) hyperhdrRestoreOff
              ++ [ (lib.getExe restoreBrightness) ];
            TimeoutStopSec = 5;
            KillMode = "mixed";
            Restart = "on-failure";
            RestartSec = 5;
            NoNewPrivileges = true;
            ProtectControlGroups = true;
            RestrictNamespaces = true;
          };
        };
      };
    };
}

# Qt/GTK theming, XDG directories, default applications and desktop
# helper scripts (rcmd, reboot-windows). The Qt style is in the darkly aspect.
{ inputs, ... }:
{
  flake.modules.homeManager.desktop =
    {
      config,
      osConfig,
      lib,
      pkgs,
      ...
    }:
    let
      # Videos open in Haruna: every video type mpv registers.
      videoDefaults = lib.genAttrs [
        "video/3gp"
        "video/3gpp"
        "video/3gpp2"
        "video/avi"
        "video/divx"
        "video/dv"
        "video/fli"
        "video/flv"
        "video/mkv"
        "video/mp2t"
        "video/mp4"
        "video/mp4v-es"
        "video/mpeg"
        "video/msvideo"
        "video/ogg"
        "video/quicktime"
        "video/vnd.avi"
        "video/vnd.divx"
        "video/vnd.mpegurl"
        "video/vnd.rn-realvideo"
        "video/webm"
        "video/x-avi"
        "video/x-flc"
        "video/x-flic"
        "video/x-flv"
        "video/x-m4v"
        "video/x-matroska"
        "video/x-mpeg2"
        "video/x-mpeg3"
        "video/x-ms-afs"
        "video/x-ms-asf"
        "video/x-msvideo"
        "video/x-ms-wmv"
        "video/x-ms-wmx"
        "video/x-ms-wvxvideo"
        "video/x-ogm"
        "video/x-ogm+ogg"
        "video/x-theora"
        "video/x-theora+ogg"
      ] (_: [ "org.kde.haruna.desktop" ]);
      rcmdPython = pkgs.python3.withPackages (ps: [ ps.pygobject3 ]);
      rcmd = pkgs.writeShellScript "rcmd" ''
        export GI_TYPELIB_PATH="${pkgs.glib.out}/lib/girepository-1.0"
        export RCMD_GIO="${pkgs.glib.bin}/bin/gio"
        export RCMD_SELF="$(readlink -f "$0")"
        exec ${rcmdPython}/bin/python3 ${../../home/rcmd/rcmd.py} "$@"
      '';
      # Vicinae command that shows rcmd's app menu (rcmd opens it by deeplink).
      rcmdMenu = inputs.vicinae.lib.${pkgs.stdenv.hostPlatform.system}.mkVicinaeExtension {
        pname = "rcmd";
        version = "1";
        src = ../../home/rcmd/vicinae;
      };
    in
    {
      qt = {
        enable = true;
        platformTheme = {
          name = "kde";
          package = pkgs.kdePackages.plasma-integration;
        };
      };
      gtk = {
        enable = true;
        # Default only: erebor-theme-opacity (theme-opacity.nix) switches
        # my.iconTheme.dark / .light with Noctalia's light/dark mode.
        iconTheme = {
          name = osConfig.my.iconTheme.dark;
          inherit (osConfig.my.iconTheme) package;
        };
      };
      xdg.userDirs = {
        enable = true;
        createDirectories = true;
        projects = "${config.home.homeDirectory}/Projects";
      };
      xdg.mimeApps = {
        enable = true;
        defaultApplications = videoDefaults // {
          "text/plain" = [ "dev.zed.Zed.desktop" ];
          "application/xhtml+xml" = [ "helium.desktop" ];
          "text/html" = [ "helium.desktop" ];
          "text/xml" = [ "helium.desktop" ];
          "x-scheme-handler/about" = [ "helium.desktop" ];
          "x-scheme-handler/http" = [ "helium.desktop" ];
          "x-scheme-handler/https" = [ "helium.desktop" ];
          # PDFs open in Okular, not the browser (Helium claims them otherwise).
          "application/pdf" = [ "okularApplication_pdf.desktop" ];
          "image/avif" = [ "org.kde.gwenview.desktop" ];
          "image/bmp" = [ "org.kde.gwenview.desktop" ];
          "image/gif" = [ "org.kde.gwenview.desktop" ];
          "image/heic" = [ "org.kde.gwenview.desktop" ];
          "image/heif" = [ "org.kde.gwenview.desktop" ];
          "image/jpeg" = [ "org.kde.gwenview.desktop" ];
          "image/jxl" = [ "org.kde.gwenview.desktop" ];
          "image/openraster" = [ "org.kde.gwenview.desktop" ];
          "image/png" = [ "org.kde.gwenview.desktop" ];
          "image/svg+xml" = [ "org.kde.gwenview.desktop" ];
          "image/svg+xml-compressed" = [ "org.kde.gwenview.desktop" ];
          "image/tiff" = [ "org.kde.gwenview.desktop" ];
          "image/webp" = [ "org.kde.gwenview.desktop" ];
          "image/x-eps" = [ "org.kde.gwenview.desktop" ];
          "image/x-icns" = [ "org.kde.gwenview.desktop" ];
          "image/x-ico" = [ "org.kde.gwenview.desktop" ];
          "image/x-portable-bitmap" = [ "org.kde.gwenview.desktop" ];
          "image/x-portable-graymap" = [ "org.kde.gwenview.desktop" ];
          "image/x-portable-pixmap" = [ "org.kde.gwenview.desktop" ];
          "image/x-psd" = [ "org.kde.gwenview.desktop" ];
          "image/x-tga" = [ "org.kde.gwenview.desktop" ];
          "image/x-webp" = [ "org.kde.gwenview.desktop" ];
          "image/x-xbitmap" = [ "org.kde.gwenview.desktop" ];
          "image/x-xcf" = [ "org.kde.gwenview.desktop" ];
          "image/x-xpixmap" = [ "org.kde.gwenview.desktop" ];
        };
      };
      home.file.".local/share/applications/ut2004.desktop".text = ''
        [Desktop Entry]
        Type=Application
        Name=Unreal Tournament 2004
        Comment=Play Unreal Tournament 2004 with the OldUnreal patch
        TryExec=ut2004
        Exec=ut2004 -norunaway
        Icon=applications-games
        Terminal=false
        Categories=Game;ActionGame;
        StartupNotify=true
      '';
      home.file.".local/bin/reboot-windows" = {
        source = osConfig.my.windowsReboot.userScript;
        executable = true;
      };
      home.file.".local/bin/rcmd" = {
        source = rcmd;
        executable = true;
      };
      xdg.dataFile."vicinae/extensions/rcmd".source = rcmdMenu;
    };
}

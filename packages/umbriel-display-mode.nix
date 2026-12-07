{
  lib,
  writeShellApplication,
  jq,
  # my.outputs.main / .hdmi.
  dp ? "DP-1",
  hdmi ? "HDMI-A-1",
}:
# Shared by the Noctalia bar button and the dashboard control API. Umbriel
# itself comes from the caller's PATH, matching the other session helpers.
writeShellApplication {
  name = "umbriel-display-mode";
  runtimeInputs = [ jq ];
  text =
    lib.replaceStrings
      [ ''dp="DP-1"'' ''hdmi="HDMI-A-1"'' ]
      [ "dp=${lib.escapeShellArg dp}" "hdmi=${lib.escapeShellArg hdmi}" ]
      (builtins.readFile ../home/umbriel/display-mode);
}

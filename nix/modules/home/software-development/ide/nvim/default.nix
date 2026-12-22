{ namespace, lib, config, pkgs, ... }:
with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.software-development.ide.neovim;
  hyprctl = "${pkgs.hyprland}/bin/hyprctl";
  real-nvim = getExe config.programs.neovim.finalPackage;
  nvim-wrapper = pkgs.writeShellScriptBin "nvim-wrapper" ''
    if [[ -z "$HYPRLAND_INSTANCE_SIGNATURE" && -z "$DISPLAY" ]]; then
      # No GUI available (e.g. plain TTY or SSH session) — just open regular neovim.
      exec ${real-nvim} "$@"
    elif [[ -n "$HYPRLAND_INSTANCE_SIGNATURE" ]]; then
      set -e -o pipefail
      # A special workspace still appears in workspace bars. Park the terminal
      # on a headless output instead, outside the physical monitors' workspaces.
      active=$(${hyprctl} -j activewindow)
      addr=$(printf '%s' "$active" | ${getExe pkgs.jq} -er '.address') || exec ${getExe pkgs.neovide} --no-fork "$@"
      workspace=$(printf '%s' "$active" | ${getExe pkgs.jq} -r '.workspace.id')
      output=NEOVIDE-HIDDEN
      exec 9>"$XDG_RUNTIME_DIR/nvim-wrapper-output.lock"
      ${pkgs.util-linux}/bin/flock 9

      # Moving the terminal off/on screen must not play Hyprland's window animation.
      noanim() { ${hyprctl} dispatch "hl.dsp.window.set_prop({ prop = 'no_anim', value = '$1', window = 'address:$addr' })" >/dev/null || true; }

      point_at_window() {
        local position
        position=$(${hyprctl} -j clients | ${getExe pkgs.jq} -er --arg addr "$1" '.[] | select(.address == $addr and .mapped) | "hl.dsp.cursor.move({ x = \((.at[0] + .size[0] / 2) | floor), y = \((.at[1] + .size[1] / 2) | floor) })"') || return 0
        ${hyprctl} dispatch "$position" >/dev/null
      }

      disable_place="if neovide_place then neovide_place:set_enabled(false) end"
      restore_terminal() {
        ${pkgs.util-linux}/bin/flock 9
        ${hyprctl} eval "$disable_place" >/dev/null || true
        noanim 1
        ${hyprctl} dispatch "hl.dsp.window.move({ workspace = $workspace, window = 'address:$addr' })" >/dev/null
        noanim 0
        # Other Neovide sessions may still be using this output.
        if ! ${hyprctl} -j workspaces | ${getExe pkgs.jq} -e --arg output "$output" 'any(.[]; .monitor == $output and .windows > 0)' >/dev/null; then
          ${hyprctl} output remove "$output" >/dev/null
        fi
        # Removing an output can warp the pointer to the first physical monitor.
        point_at_window "$addr"
        ${pkgs.util-linux}/bin/flock -u 9
      }
      trap restore_terminal EXIT
      trap 'exit 130' INT
      trap 'exit 143' TERM
      trap 'exit 129' HUP
      if ! ${hyprctl} -j monitors | ${getExe pkgs.jq} -e --arg output "$output" 'any(.[]; .name == $output)' >/dev/null; then
        ${hyprctl} output create headless "$output" >/dev/null
      fi
      hidden_workspace=$(${hyprctl} -j monitors | ${getExe pkgs.jq} -er --arg output "$output" '.[] | select(.name == $output) | .activeWorkspace.id')
      noanim 1
      ${hyprctl} dispatch "hl.dsp.window.move({ workspace = $hidden_workspace, follow = false, window = 'address:$addr' })" >/dev/null
      noanim 0
      # Open the window directly on the terminal's workspace (a move after
      # mapping would animate). Not "silent": the new window must take focus,
      # else focus stays on the parked terminal and the cursor follows it to
      # the hidden output. The rule stays on only until the window maps, while
      # the lock keeps other launches from racing it.
      ${hyprctl} eval "_G.neovide_place = hl.window_rule({ name = 'neovide-place-$$', match = { class = 'neovide' }, workspace = '$workspace' })" >/dev/null
      env -u HL_INITIAL_WORKSPACE_TOKEN ${getExe pkgs.neovide} --no-fork "$@" 9>&- 2>/dev/null &
      neovide_pid=$!
      while kill -0 "$neovide_pid" 2>/dev/null &&
        ! neovide_addr=$(${hyprctl} -j clients | ${getExe pkgs.jq} -er --argjson pid "$neovide_pid" '.[] | select(.pid == $pid and .mapped) | .address'); do
        sleep 0.05
      done
      ${hyprctl} eval "$disable_place" >/dev/null
      # Use the mapped window, not a saved cursor position on another display.
      if [[ -n "$neovide_addr" ]]; then point_at_window "$neovide_addr"; fi
      ${pkgs.util-linux}/bin/flock -u 9
      wait "$neovide_pid"
    else
      win_id=$(${getExe pkgs.xdotool} getactivewindow)
      ${getExe pkgs.xdotool} windowunmap "$win_id"
      ${getExe pkgs.neovide} "$@" 2>/dev/null
      ${getExe pkgs.xdotool} windowmap "$win_id"
    fi
  '';
  nvim-wrapper-executable = getExe nvim-wrapper;
in
{
  options.${namespace}.software-development.ide.neovim = with types; {
    enable = mkBoolOpt false "Whether or not to enable neovim.";
  };

  config = mkIf cfg.enable {
    # Runtime monitor rules disappear on reload, letting the auto-position rule
    # insert this output between physical displays after a rebuild.
    wayland.windowManager.hyprland.extraConfig = mkIf config.wayland.windowManager.hyprland.enable ''
      hl.monitor({ output = "NEOVIDE-HIDDEN", mode = "640x480@60", position = "-100000x-100000", scale = 1 })
    '';

    programs.neovim = {
      enable = true;
      defaultEditor = true;
      withPython3 = true;
      withNodeJs = true;
      initLua = mkForce ""; # in order to put my own init.lua configuraiton
      # TODO: understand why this is working although it is not documented
      extraPackages = with pkgs; [
        ripgrep
        nixpkgs-fmt
        xclip
        fd
        silicon
        lua51Packages.luarocks
        statix # nix linter

        # languages
        gcc
        go
        # rust
        cargo
        rustc
        # markdown
        marksman
      ];
    };
    programs.neovide = {
      enable = true;
      settings = {
        fork = false;
        frame = "full";
        idle = true;
        maximized = false;
        # neovim-bin = "/usr/bin/nvim";
        no-multigrid = false;
        srgb = false;
        # Let Noice attach to the command line and messages during startup.
        startup-message-capture = false;
        tabs = true;
        theme = "auto";
        mouse-cursor-icon = "arrow";
        title-hidden = true;
        vsync = true;
        wsl = false;

        font = {
          normal = [ "JetBrainsMono Nerd Font" ];
          size = mkForce 11.0;
        };
      };
    };
    home.shellAliases = rec {
      nvim = nvim-wrapper-executable;
      n = nvim;
      cn = "clear;${nvim}";
    };

    xdg.mimeApps.defaultApplications = {
      "text/plain" = "neovide.desktop";
    };
  };
}

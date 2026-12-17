{ namespace, lib, config, pkgs, ... }:
with lib;
with lib.${namespace};
let
  cfg = config.${namespace}.terminal;

  # Resize each Alacritty window's font to the largest size that still leaves at
  # least minColumns columns. The column count is read from the pty of the
  # window's shell (its size is Alacritty's grid size). Listens to Hyprland
  # socket2 layout events and applies the new size over alacritty's IPC socket.
  alacrittyAutofont = pkgs.writeShellApplication {
    name = "alacritty-autofont";
    runtimeInputs = with pkgs; [ socat jq hyprland alacritty coreutils procps ];
    text = ''
      base_font=${toString config.programs.alacritty.settings.font.size}
      min_cols=${toString cfg.autofont.minColumns}
      min=${toString cfg.autofont.minFont}
      max=${toString cfg.autofont.maxFont}

      sock="$XDG_RUNTIME_DIR/hypr/$HYPRLAND_INSTANCE_SIGNATURE/.socket2.sock"
      declare -A last=()

      # Apply the width-based size to every Alacritty window. Returns 1 if any
      # window could not be updated yet (new window's IPC socket not up yet, or
      # the IPC call failed), so the caller retries. The cache only records
      # successful applies; otherwise a window that failed once would never be retried.
      apply_all() {
        local pending=0 socks
        while read -r addr pid; do
            # the window's shell owns the pty whose size is Alacritty's grid
            tty=""
            for child in $(pgrep -P "$pid" 2>/dev/null); do
              t=$(ps -o tty= -p "$child" 2>/dev/null | tr -d ' ')
              if [[ $t == pts/* ]]; then tty=/dev/$t; break; fi
            done
            if [ -z "$tty" ] || ! read -r _ cols < <(stty -F "$tty" size 2>/dev/null) || [ "''${cols:-0}" -lt 1 ]; then
              pending=1
              continue
            fi
            cur=''${last[$addr]:-$base_font}
            # for a fixed window width, columns scale as 1/size: cols(s) = cols * cur / s.
            # Largest size that keeps at least min_cols columns, clamped to [min, max].
            size=$(( cols * cur / min_cols ))
            ((size < min)) && size=$min
            ((size > max)) && size=$max
            # skip the IPC call when this window is already at this size
            [ "$size" = "$cur" ] && continue
            # one Alacritty process per window: target only that process's IPC socket
            socks=( "$XDG_RUNTIME_DIR"/Alacritty-*-"$pid".sock )
            if [ ! -S "''${socks[0]}" ] || ! alacritty msg --socket "''${socks[0]}" config "font.size=$size" >/dev/null 2>&1; then
              pending=1
              continue
            fi
            last[$addr]=$size
        done < <(hyprctl clients -j | jq -r '.[] | select(.class == "Alacritty") | "\(.address) \(.pid)"' 2>/dev/null)
        return $pending
      }

      # Any layout-changing event: resize every Alacritty window, since tiling
      # one window (e.g. a new split) changes the width of its neighbours too.
      # Retry briefly while a new window's socket is still coming up.
      on_event() {
        sleep 0.1
        for _ in 1 2 3 4 5 6 7 8 9 10; do
          apply_all && return 0
          sleep 0.3
        done
      }

      socat -U - "UNIX-CONNECT:$sock" | while read -r line; do
        case $line in
          movewindow*|resizewindow*|openwindow*|closewindow*|changefloatingmode*|fullscreen*|activewindow*|workspace*) on_event ;;
        esac
      done
    '';
  };
in
{
  options.${namespace}.terminal = with types; {
    enable = mkBoolOpt false "Whether or not to enable terminal.";
    autofont = {
      enable = mkBoolOpt false "Scale Alacritty's font size with its window width (requires Hyprland).";
      minFont = mkIntOpt 12 "Smallest font size the autofont listener applies.";
      maxFont = mkIntOpt 25 "Largest font size the autofont listener applies.";
      minColumns = mkIntOpt 80 "Minimum columns a window keeps. The font is the largest size that still leaves at least this many columns.";
    };
  };

  config = mkIf cfg.enable {
    systemd.user.services.alacritty-autofont = mkIf cfg.autofont.enable {
      Unit = {
        Description = "Scale Alacritty font size with window width";
        After = [ "graphical-session.target" ];
        PartOf = [ "graphical-session.target" ];
      };
      Service = {
        Type = "simple";
        ExecStart = "${alacrittyAutofont}/bin/alacritty-autofont";
        Restart = "on-failure";
        RestartSec = 5;
      };
      Install.WantedBy = [ "graphical-session.target" ];
    };

    # install nerdfont
    # run 'fc-cache -rf' when changing/installing fonts
    home.packages = with pkgs; [ nerd-fonts.jetbrains-mono ];

    # install alacritty
    programs.alacritty = {
      enable = true;

      # alacritty configuration file
      settings = {
        window = {
          padding = {
            x = 4;
            y = 8;
          };
          decorations = "full";
          startup_mode = "Windowed";
          title = "Alacritty";
          dynamic_title = true;
          decorations_theme_variant = "None";
        };

        font =
          let
            jetbrainsMono = style: {
              family = "JetBrainsMono Nerd Font";
              inherit style;
            };
          in
          {
            size = mkForce 25;
            # normal = jetbrainsMono "Regular";
            bold = jetbrainsMono "Bold";
            italic = jetbrainsMono "Italic";
            bold_italic = jetbrainsMono "Bold Italic";
          };

        cursor = { style = "Block"; };

        env = {
          TERM = "alacritty";
          COLORTERM = "truecolor";
          WINIT_X11_SCALE_FACTOR = "1.0"; # better text size in multiplee monitorrs
        };

        general.live_config_reload = true;
      };
    };
    home.sessionVariables = {
      TERM = "alacritty";
      TERMINAL = "alacritty";
    };
    xdg.mimeApps = {
      enable = true;
      # to get mime type run: file -b --mime-type <file_name>
      defaultApplications = {
        "terminal" = "alacritty.desktop";
        "x-scheme-handler/terminal" = "alacritty.desktop";
      };
    };
    # FIX: not working in GNOME
    xdg.terminal-exec = {
      enable = false;
      package = pkgs.alacritty;
      settings = {
        GNOME = [
          # "com.raggesilver.BlackBox.desktop"
          # "org.gnome.Terminal.desktop"
          "alacritty.desktop"
          "Alacritty.desktop"
        ];
        default = [
          "alacritty.desktop"
          "Alacritty.desktop"
        ];
      };
    };
  };
}

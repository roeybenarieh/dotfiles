# AGENTS.md

Project instructions for coding agents working in this repository.

## Privileged commands: VM only

Whenever an agent needs `sudo` or equivalent root privileges, ask the user for approval to use the test VM first (see the testing section below), then run the privileged command **inside the guest**, never on the host. Confirm the command targets the guest before running it. Host `sudo`, `su`, `doas`, `pkexec`, or host-root execution through another tool are not substitutes. If a task genuinely requires host privileges and cannot be validated in the VM, explain the limitation and leave the host operation to the user.

## Expensive commands: ask first

Always ask the user for permission before running CPU/RAM-expensive commands (large builds, full rebuilds, heavy evals, etc.).

Examples of expensive commands:

- `just dry-rebuild` (full evaluation of the system configuration)
- `just rebuild`, `just test-vm-rebuild`, `nixos-rebuild build/switch`
- `nix build .#nixosConfigurations.<system>...` (building system closures or packages)

## Nix module placement

Nix code that only makes sense in the context of subject X belongs in X's module, even if it configures another program. Example: a Chromium bookmark for the Prometheus UI goes in the prometheus module, so disabling prometheus also removes the bookmark.

## Activation scripts vs. systemd user services

Prefer a `systemd.user.services` oneshot (`Type = "oneshot"; RemainAfterExit = true; Install.WantedBy = [ "default.target" ];`) over `home.activation` for work that does not have to run inside the switch. Use `home.activation` only when one of these holds:

- It must run before or after a specific Home Manager step, such as `linkGeneration` or `writeBoundary`, and systemd cannot express that ordering. Example: `codexRemoveWritableConfig` / `codexWritableConfig`.
- It must run on every switch and the timing matters, such as clearing a cache that goes stale whenever packages change. Example: `clearRofiDrunCache`.
- It needs the switch's own environment or output, for example a path that only exists during activation.

Otherwise use a user service. It runs at login, retries on failure, and is visible in `systemctl --user status`. It does not block or fail `home-manager switch`, and it has no 60-second network-timeout risk during a switch. Make the script idempotent: check whether the work is already done and exit early. Use `systemd` for network-dependent work.

Use a NixOS `systemd.services` unit (not a user service) for work that must run as root or before login.

## Overview

NixOS + Home Manager dotfiles using [Nix Flakes](https://nixos.wiki/wiki/Flakes) and [Snowfall Lib](https://snowfall.org/guides/lib/quickstart/) for modular configuration. Namespace: `extra`.

## Common Commands

```bash
just rebuild              # Rebuild and switch NixOS system config + Home Manager (sudo) — user must run this interactively.
just dry-rebuild          # Stage flake files and all of nix/, then dry-build (ask permission first)
just format               # Format all Nix files with treefmt
just update-all-dependencies  # Update flake.lock
just collect-garbage      # Run nix-collect-garbage
just rollback-user        # Interactively roll back to a previous HM generation (fzf)
just debug                # Open nixos-rebuild REPL (press :r to reload)
just show-dependencies    # Visualize package dependency tree (nix-tree)
just show-flake           # Show flake outputs
just copy-existing-nixos-config <system>  # Copy /etc/nixos/* into the repo for a given system
just test-vm              # Ask the user before starting/restarting or using the isolated VM
just test-vm-rebuild      # Rebuild the running VM's config via SSH (after making host changes)
just test-vm-reset        # Destroy the VM disk image and start completely fresh
```

**Important:** Nix Flakes only see tracked files. Build recipes use `_base_nix_git_stage` to stage additions, modifications, and deletions in `flake.nix`, `flake.lock`, and all of `nix/` (including packages, patches, scripts, and hidden files). If a configuration source is added outside these paths, extend this shared helper so every build recipe includes it.

## Architecture

### Directory Layout

```
nix/
├── flake.nix           # Flake definition, all external inputs declared here
├── lib/module/         # Shared helper functions (mkOpt, mkBoolOpt, enabled, disabled, etc.)
├── homes/x86_64-linux/roey/  # Home Manager entry point
├── systems/x86_64-linux/     # NixOS system configurations (laptop, home-computer)
└── modules/
    ├── home/           # Home Manager modules (per-user config)
    └── nixos/          # NixOS modules (system-level config)
```

### Snowfall Lib Convention

Snowfall auto-discovers modules, homes, and systems by directory structure — no manual imports needed. Every module receives `{ namespace, lib, config, pkgs, ... }` and follows this pattern:

```nix
{ namespace, lib, config, pkgs, ... }:
with lib;
with lib.${namespace};  # brings mkBoolOpt, enabled, disabled, etc. into scope
let
  cfg = config.${namespace}.<module-name>;
in
{
  options.${namespace}.<module-name> = with types; {
    enable = mkBoolOpt false "Enable <module-name>.";
  };

  config = mkIf cfg.enable {
    # ...
  };
}
```

Options are exposed under `extra.<module-name>` and enabled in `nix/homes/` or `nix/systems/`.

### Key Lib Helpers (`nix/lib/module/`)

- `mkOpt type default desc` / `mkOpt' type default desc` — generic option
- `mkBoolOpt default desc` / `mkBoolOpt'` — boolean option
- `mkStrOpt`, `mkIntOpt`, `mkListOpt` — typed variants
- `enabled` / `disabled` — shorthand for `{ enable = true/false; }`

### Styling

[Stylix](https://stylix.danth.me/) provides unified theming. Stylix configuration lives in `nix/modules/home/stylix/`. Do not hardcode colors or fonts in individual modules; use Stylix theme variables instead.

### Notable Flake Inputs

| Input                | Purpose                   |
| -------------------- | ------------------------- |
| `nixpkgs` (nixos-unstable) | Fully Hydra-cached packages |
| `llm-agents-nix`     | opencode/claude-code/codex (own nixpkgs, numtide cache) |
| `home-manager`       | User-level config         |
| `stylix`             | Unified theming           |
| `spicetify-nix`      | Spotify customization     |
| `nur`                | Nix User Repository       |
| `claude-desktop`     | Claude Desktop app        |
| `grafana-dashboards` | GitLab Grafana dashboards |

### CI

GitHub Actions runs on push/PR: flake lock staleness check, git-leaks secret scanning, Nix formatting check (`treefmt`), and FlakHub publishing.

## Workflow Guidelines

**Dry-run before declaring done:** After making any Nix config changes, ask permission for the expensive evaluation, then always use this recipe to catch evaluation errors before telling the user you're finished:

```bash
just dry-rebuild
```

Do not invoke `nixos-rebuild dry-build` directly or assemble an ad hoc staging command; the recipe handles staging consistently. Fix any errors that appear, then re-run the recipe until it succeeds cleanly. If approval is not given, report dry-build verification as pending. Only after success tell the user to run `just rebuild` in their terminal.

**Fonts:** When making any font-related changes, run `fc-cache -rf` after rebuilding to refresh the font cache.

**Nix lookups:** Prefer the NixOS MCP; follow its tool-provided instructions. For this repo's flake inputs, use `source: "/home/roey/.dotfiles"`.

**Exact option declarations:** When you need the declaration path from this system's evaluated configuration, use:

```bash
nix eval .#nixosConfigurations.<system>.options.<option.path>.declarations
```

Read the returned path with the NixOS MCP — never use `find /nix/store`.

**Built package output** (shipped config files, man pages, etc.): get the path with the following, then read it with the MCP:

```bash
nix build .#nixosConfigurations.<system>.config.services.<name>.package --no-link --print-out-paths
```

**Task observer:** Invoke `task-observer` at the start of every session involving tool use or multi-step work.

## Testing in an isolated environment (ask first)

The `test-vm` system (`nix/systems/x86_64-linux/test-vm/`) uses the same desktop modules as the laptop and shares the host `/nix/store` — **nothing is re-downloaded**. It runs headless Hyprland (pixman software rendering, no GPU needed) inside QEMU/KVM and exposes the desktop via `wayvnc` → noVNC.

### When to use a test environment

Ask the user for approval to use the test VM whenever:

- A command requires `sudo` or equivalent root privileges (see "Privileged commands")
- A config change affects a service, daemon, or app that needs to be started to verify
- A GUI feature needs to be visually confirmed (window behaviour, keybindings, app layout)
- The agent needs to click on something to verify it works
- A change might break the desktop or login flow

For unprivileged checks, use the VM only when a dry-build alone cannot confirm correctness.

### VM

Before starting or reusing the VM, explain why it is needed and wait for the user's approval. Once approved, run `just test-vm` from `/home/roey/.dotfiles` if needed and keep it running in a persistent terminal/background session while using the guest. Ask again before restarting or resetting it. If approval is not given, report VM-dependent verification as pending.

`just test-vm` polls internally until SSH command execution, VNC/noVNC, and both MCP initialization handshakes succeed, then prints `VM ready — SSH + VNC/noVNC + Hypruse MCP + NixOS MCP` with connection details and holds. Wait for that message instead of making separate SSH readiness attempts. Startup times out after roughly three minutes with unavailable services listed; check `/tmp/test-vm-console.log` and `/tmp/test-vm-novnc.log` on failure. MCP readiness confirms the endpoints respond, not that a user has logged into Hyprland. Pressing Ctrl-C in that terminal kills the VM and noVNC. Agent workflow:

1. Use `hypruse` to inspect the desktop and open `http://localhost:6080/vnc.html` in a browser.
2. Connect (no VNC password)
3. Use `hypruse` on the host browser window with screenshots, zoom, and focused input to interact with the guest desktop through the noVNC canvas. Confirm the browser window address before sending input; host desktop controls do not directly target guest windows.
4. During an approved VM testing session, edit config files, then run `just test-vm-rebuild`:
   - Stages all nix files, then SSHes into the running VM as root (key-based, no password)
   - Runs `nixos-rebuild switch --flake /dotfiles#test-vm` inside the VM
   - The VM mounts the host dotfiles repo at `/dotfiles` — no copy needed
   - Packages already in the host `/nix/store` are reused instantly
5. Reload the noVNC page or re-check the GUI to verify the change
6. View serial console (boot messages): `! tail -f /tmp/test-vm-console.log`
7. Full reset (destroys disk image): `! just test-vm-reset`

The disk image `test-vm.qcow2` persists between runs in the dotfiles root directory.

### Driving the VM GUI (agent permission granted)

When a GUI check is needed inside the VM, the agent uses the **VM's own Hypruse MCP** at `http://localhost:8081/mcp` (not the host `mcp__Hypruse__*` tools, which control the host desktop). The user has granted permission for this, so do not ask again within an approved VM session.

- Call tools over MCP JSON-RPC: `initialize` (read the `mcp-session-id` response header), then `notifications/initialized`, then `tools/call` with the same session id. Use `./scripts/vmmcp.sh <tool> '<json-args>'` from the repository root.
- Tools match the host Hypruse: `desktop`, `launch`, `screenshot` (`lossless=true` for PNG; the image comes back base64 in `result.content[].data`, decode it to a file and view it), `ui`, `marks`, `click_ui`, `keyboard`, `pointer`, `zoom`.
- Guest desktop state: a Hyprland session for `roey` must be running (see below). `desktop` must report a `Virtual-1` monitor at 1280x800.

Known guest setup issues and workarounds (VM only, not persistent):

- **No session:** the greeter (`plasmalogin`) owns the DRM device. Stop it (`systemctl stop plasmalogin`), then start Hyprland as `roey` with `XDG_RUNTIME_DIR=/run/user/1000` (script on the guest's `/tmp`). Restart `hypruse-mcp` afterwards so it picks up `HYPRLAND_INSTANCE_SIGNATURE`.
- **Bootloader step fails** in `nixos-rebuild switch` (no `/boot`): run `mkdir -p /boot && mount -t tmpfs tmpfs /boot` in the guest first, then rerun the switch.
- **Git refuses `/dotfiles`** inside the guest: `git config --global --add safe.directory /dotfiles`.
- **`Too many open files in system`** during a guest rebuild: the host virtiofsd for `/nix/store` is out of fds. Restart the VM (ask first).
- **home-manager clobber:** a pre-existing unmanaged file on the VM disk (e.g. `~/.codex/config.toml`) blocks activation. Remove it in the guest and restart `home-manager-roey`.
- **Bootloader in `switch-to-configuration`:** the guest has no ESP, so `check-mountpoints` fails even though the new generation is already active. Creating `/boot` as a tmpfs (`mkdir -p /boot && mount -t tmpfs tmpfs /boot`) before the switch lets it finish.
- **Verifying a GUI app's output:** the agent is expected to check this itself through the guest Hypruse MCP (`./scripts/vmmcp.sh`), not ask the user. Use `screenshot` with `lossless=true`, decode the base64 image, and read it.

### Revert test-only VM changes

If you change `nix/systems/x86_64-linux/test-vm/` (for example, enabling a module so it can be exercised in the VM) only to verify something, undo that change when the work is finished, then unstage it. Confirm with `git diff HEAD -- nix/systems/x86_64-linux/test-vm/` that nothing test-only remains. Keep the change only if the user explicitly asks for it to stay. Also stop the VM and noVNC when done.

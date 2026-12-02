default:
  @just --list

# Machine that performs the build for rebuild-remote (override: just build_host=<host> rebuild-remote ...)
# Prefer the home LAN address when its SSH port answers within 2s, else fall back to the tailnet.
build_host := `if timeout 2 bash -c '</dev/tcp/10.100.102.125/22' 2>/dev/null; then echo remote@10.100.102.125; else echo remote@server; fi`

# SSH options for nix remote builds/copies, exported so every recipe gets NIX_SSHOPTS
export NIX_SSHOPTS := "-F " + env_var('HOME') + "/.ssh/config -i " + env_var('HOME') + "/.ssh/id_ed25519 -o UserKnownHostsFile=" + env_var('HOME') + "/.ssh/known_hosts"

# base files needed to be staged by git before building something in nix
_base_nix_git_stage:
  git add --all -- flake.nix flake.lock nix/

[group('nix')]
format:
  treefmt

[group('nix')]
show-dependencies:
  nix-tree .

[group('nix')]
explore-dependencies output="/tmp/nix-dependency-graph.html":
  #!/usr/bin/env bash
  set -euo pipefail
  nix-store -q --graph /run/current-system "$HOME/.local/state/nix/profiles/home-manager" \
    | python3 scripts/nix-graph-viewer.py {{output}} \
      . "nixosConfigurations.laptop.config.environment.systemPackages,homeConfigurations.roey.config.home.packages" \
      "NixOS=/run/current-system" "Home Manager=$HOME/.local/state/nix/profiles/home-manager"
  xdg-open {{output}}

[group('nix')]
rollback-user:
  bash $(home-manager generations | fzf | awk -F '-> ' '{print $2 "/activate"}')

# Stage all configuration sources, then check the rebuild without building or switching.
[group('nix')]
dry-rebuild: _base_nix_git_stage
  nixos-rebuild dry-build --flake . --build-host {{build_host}}

[group('nix')]
rebuild: _base_nix_git_stage
  # -C: compress SSH traffic to the build host. ControlMaster/ControlPersist: reuse one connection for the
  # many copy/build SSH calls nixos-rebuild makes, instead of a fresh handshake each time.
  sudo NIX_SSHOPTS="$NIX_SSHOPTS -C -o ControlMaster=auto -o ControlPath=/tmp/nix-ssh-%C -o ControlPersist=10m" nice -19 nixos-rebuild switch --flake . --build-host {{build_host}} --use-substitutes

# Build the server configuration on the server itself (remote build), then switch it over SSH.
[group('nix')]
rebuild-server: _base_nix_git_stage
  nixos-rebuild switch --flake .#server --build-host remote@server --target-host remote@server --use-substitutes --elevate=sudo --ask-sudo-password

# Boot the test VM's login screen and desktop via noVNC on localhost:6080.
[group('nix')]
test-vm: _base_nix_git_stage
  #!/usr/bin/env bash
  set -euo pipefail
  vm=$(nix build .#nixosConfigurations.test-vm.config.system.build.vm --no-link --print-out-paths)
  novnc=$(nix build "nixpkgs#novnc" --no-link --print-out-paths)
  "$novnc/bin/novnc" --listen 127.0.0.1:6080 --vnc localhost:5950 >/tmp/test-vm-novnc.log 2>&1 &
  novnc_pid=$!
  vm_pid=
  trap 'kill ${vm_pid:+"$vm_pid"} "$novnc_pid" 2>/dev/null || true; wait 2>/dev/null || true' EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  "$vm/bin/run-test-vm-vm" </dev/null >/tmp/test-vm-console.log 2>&1 &
  vm_pid=$!
  timeout 190s python3 scripts/test-vm-ready.py "$vm_pid" "$novnc_pid" || {
    echo "VM readiness check failed; see /tmp/test-vm-console.log and /tmp/test-vm-novnc.log" >&2
    exit 1
  }
  echo "VM ready — SSH + VNC/noVNC + Hypruse MCP + NixOS MCP"
  echo "SSH command:  ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@localhost"
  echo "VNC Browser:  http://localhost:6080/vnc.html"
  echo "Hypruse MCP:  http://localhost:8081/mcp"
  echo "NixOS MCP:    http://localhost:8082/mcp"
  echo "Boot log: tail -f /tmp/test-vm-console.log | Stop: Ctrl-C"
  wait "$vm_pid"

# Rebuild the running test VM's config over SSH after making host changes.
[group('nix')]
test-vm-rebuild: _base_nix_git_stage
  ssh -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@localhost \
    "nixos-rebuild switch --flake /dotfiles#test-vm"

# Destroy the test VM's disk image so the next 'just test-vm' starts completely fresh.
[group('nix')]
test-vm-reset:
  rm -f test-vm.qcow2

[group('nix')]
copy-existing-nixos-config system:
  @if [ -d "./nix/systems/x86_64-linux/{{system}}" ]; then \
    cp /etc/nixos/* ./nix/systems/x86_64-linux/{{system}}; \
  else \
    echo "System '{{system}}' does NOT exist nix/systems/x86_64-linux"; \
  fi

[group('nix')]
show-flake:
  nix flake show

[group('nix')]
update-all-dependencies:
  sudo NIX_SSHOPTS="$NIX_SSHOPTS" nix flake update && just rebuild && just collect-garbage

  # NOTE: after collecting garbage, I re-fetch the flake to store in order for neovim to not complaint that the flake doesn't exists
[group('nix')]
collect-garbage days="30" home_manager_days="90" nixos_days="90":
  sudo NIX_SSHOPTS="$NIX_SSHOPTS" nix-env -p /nix/var/nix/profiles/system --delete-generations {{nixos_days}}d \
  && nix-env -p ~/.local/state/nix/profiles/home-manager --delete-generations {{home_manager_days}}d \
  && nix-collect-garbage --delete-older-than {{days}}d \
  && nix flake prefetch # prefetch-inputs

[group('nix')]
debug:
  echo press ':r' to reload variables \
  && nixos-rebuild repl --flake . --build-host {{build_host}}

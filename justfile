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

# Graph installed packages in the browser. --all-systems maps every NixOS and Home Manager config in the flake (builds them); one that does not build is mapped from its packages, skipping any that fail. --no-open only writes the file.
[group('nix')]
explore-dependencies *args:
  #!/usr/bin/env bash
  set -euo pipefail
  output=/tmp/nix-dependency-graph.html
  all_systems=false
  open_html=true
  for arg in {{args}}; do
    case "$arg" in
      --all-systems) all_systems=true ;;
      --no-open) open_html=false ;;
      -*) echo "unknown flag: $arg" >&2; exit 1 ;;
      *) output=$arg ;;
    esac
  done
  roots=()
  labels=()
  list_attrs=""
  banner="Packages installed on this machine: the NixOS system and the Home Manager profile. Each dot is a Nix store path, and each line links a path to one it depends on. Click a dot for details."
  if [ "$all_systems" = true ]; then
    just _base_nix_git_stage
    skipped=()
    map_packages() {
      local attr=$1 label=$2 lines kind value out outs complete
      local drvs=()
      echo "warning: $label does not build; mapping its packages instead" >&2
      if ! lines=$(NIXPKGS_ALLOW_INSECURE=1 nix eval --impure --raw ".#$attr" --apply "$(cat scripts/nix-graph-packages.nix)"); then
        skipped+=("$label")
        return
      fi
      while read -r kind value; do
        case "$kind" in
          drv)
            if [ -e "$value" ]; then
              drvs+=("$value")
            else
              skipped+=("$label: ${value#/nix/store/*-}")
            fi
            ;;
          skip) skipped+=("$label: $value (does not evaluate)") ;;
        esac
      done <<< "$lines"
      if [ ${#drvs[@]} -gt 0 ]; then
        nix-store --realise --keep-going "${drvs[@]}" > /dev/null || true
      fi
      for value in "${drvs[@]}"; do
        complete=true
        outs=$(nix-store -q --outputs "$value") || complete=false
        for out in $outs; do
          [ -e "$out" ] || complete=false
        done
        if [ "$complete" = true ]; then
          for out in $outs; do
            roots+=("$out")
            labels+=("$label=$out")
          done
        else
          skipped+=("$label: ${value#/nix/store/*-}")
        fi
      done
    }
    # Map only: allow insecure packages here. Builds only populate the store; nothing is installed or activated.
    nixos_names=$(nix eval --raw .#nixosConfigurations --apply 'c: builtins.concatStringsSep " " (builtins.attrNames c)')
    for name in $nixos_names; do
      if store_path=$(NIXPKGS_ALLOW_INSECURE=1 nix build --impure --no-link --print-out-paths ".#nixosConfigurations.$name.config.system.build.toplevel"); then
        roots+=("$store_path")
        labels+=("NixOS ($name)=$store_path")
      else
        map_packages "nixosConfigurations.$name" "NixOS ($name)"
      fi
      list_attrs+="nixosConfigurations.$name.config.environment.systemPackages,"
    done
    home_names=$(nix eval --raw .#homeConfigurations --apply 'c: builtins.concatStringsSep " " (builtins.attrNames c)')
    for name in $home_names; do
      if store_path=$(NIXPKGS_ALLOW_INSECURE=1 nix build --impure --no-link --print-out-paths ".#homeConfigurations.$name.activationPackage"); then
        roots+=("$store_path")
        labels+=("Home Manager ($name)=$store_path")
      else
        map_packages "homeConfigurations.$name" "Home Manager ($name)"
      fi
      list_attrs+="homeConfigurations.$name.config.home.packages,"
    done
    list_attrs=${list_attrs%,}
    banner="Packages of every config in this flake: NixOS (${nixos_names// /, }) and Home Manager (${home_names// /, }). Each dot is a Nix store path, and each line links a path to one it depends on. Click a dot for details. Configs that do not build are mapped from their packages; packages that fail are left out."
    if [ ${#skipped[@]} -gt 0 ]; then
      printf 'warning: skipped %s\n' "${skipped[@]}" >&2
    fi
  else
    home_profile="$HOME/.local/state/nix/profiles/home-manager"
    roots=(/run/current-system "$home_profile")
    labels=("NixOS=/run/current-system" "Home Manager=$home_profile")
    list_attrs="nixosConfigurations.laptop.config.environment.systemPackages,homeConfigurations.roey.config.home.packages"
  fi
  nix-store -q --graph "${roots[@]}" \
    | python3 scripts/nix-graph-viewer.py --banner "$banner" "$output" . "$list_attrs" "${labels[@]}"
  if [ "$open_html" = true ]; then
    xdg-open "$output"
  fi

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
[arg("days", long="days")]
[arg("home_manager_days", long="home")]
[arg("nixos_days", long="nixos")]
collect-garbage days="30" home_manager_days="90" nixos_days="90":
  sudo NIX_SSHOPTS="$NIX_SSHOPTS" nix-env -p /nix/var/nix/profiles/system --delete-generations {{nixos_days}}d \
  && nix-env -p ~/.local/state/nix/profiles/home-manager --delete-generations {{home_manager_days}}d \
  && nix-collect-garbage --delete-older-than {{days}}d \
  && nix flake prefetch # prefetch-inputs

[group('nix')]
debug:
  echo press ':r' to reload variables \
  && nixos-rebuild repl --flake . --build-host {{build_host}}

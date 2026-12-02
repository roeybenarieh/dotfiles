# My dotfiles

<p align="center">
    <a href="https://nixos.wiki/wiki/Flakes">
        <img src="https://img.shields.io/static/v1?label=Nix Flake&message=check&style=flat&logo=nixos&colorA=24273A&colorB=9173ff&logoColor=CAD3F5">
    </a>
</p>

Desktop wallpaper  
![alt text](./assets/wallpaper.png)

Specs:

- Linux compatible only

## Installation

```bash
git clone git@github.com:roeybenarieh/dotfiles.git ~/.dotfiles
cd ~/.dotfiles
stow .
```

## Installation using home manager(No Nixos)

```bash
# install nix command line
sh <(curl -L https://nixos.org/nix/install) --no-daemon

# install home-manager
nix-channel --add https://github.com/nix-community/home-manager/archive/master.tar.gz home-manager
nix-channel --update
nix-shell '<home-manager>' -A install # if this command doesn't work, logout and in and try again

# build user configuration
home-manager switch --flake .#roey --extra-experimental-features nix-command --extra-experimental-features flakes
```

## Installation using NixOS

```bash
# install home-manager
nix-channel --add https://github.com/nix-community/home-manager/archive/master.tar.gz home-manager
nix-channel --update
nix-shell '<home-manager>' -A install # if this command doesn't work, logout and in and try again

# build user configuration
home-manager switch --flake .#roey --extra-experimental-features nix-command --extra-experimental-features flakes


# generate a new hardware-configuration.nix file
nixos-generate-config --dir ./tmp
cp ./tmp/hardware-configuration.nix ./nix/hosts/roey-nixos

# build system configuration
sudo nixos-rebuild switch --show-trace --flake .#roey-nixos

# reboot to make eveything take affect
reboot
```

Some of the things manually needed to be created:

- set up Google-authenticator at ~/.google_authenticator
- set up Dexcom username and password for Qtile bar at ~/.local/state/qtile-config/config.txt
- set up Neovim at ~/.config/nvim
- configure laptop to automatically connect to Iphone bluetooth connection via bluejay
- create LiteLLM API keys file at `/etc/litellm-secrets` (root-owned, mode 600) — see `nix/modules/nixos/litellm/default.nix` for the required keys (ANTHROPIC_API_KEY, GEMINI_API_KEY, GROQ_API_KEY, OPENROUTER_API_KEY, CEREBRAS_API_KEY, SAMBANOVA_API_KEY, HF_TOKEN, LITELLM_UI_USERNAME, LITELLM_UI_PASSWORD)

## OpenCode Manager over Tailscale

`extra.opencode-manager.enable` (NixOS, on `server`) runs [OpenCode Manager](https://github.com/chriswritescode-dev/opencode-manager) in Docker. The server is the only OpenCode server; other machines are clients. Its port is opened on `tailscale0` only, so it is reachable from devices on the tailnet and not the LAN.

- Runtime secrets (`ADMIN_EMAIL`, `ADMIN_PASSWORD`) live in `/home/remote/.config/opencode-manager/env`, outside the Nix store.
- Sessions run on `server`. The laptop attaches to it with `ocm` (see the OpenCode Manager CLI docs).

### Connecting a client to the Manager

Clients only need the `ocm` CLI. They do not run their own OpenCode server. Nix installs `ocm` and signs each client in to the Manager at login.

#### One-time setup

Both machines keep one file, `env`, with the same `INTERNAL_TOKEN`. The server also keeps the admin credentials there.

1. On the laptop, generate the token and write the env file:

   ```bash
   mkdir -p ~/.config/opencode-manager
   (umask 077; printf 'INTERNAL_TOKEN=%s\n' "$(openssl rand -hex 32)" > ~/.config/opencode-manager/env)
   ```

2. On the server, add the admin credentials and copy the same `INTERNAL_TOKEN` line from the laptop. Run this from the laptop:

   ```bash
   token=$(sed -n 's/^INTERNAL_TOKEN=//p' ~/.config/opencode-manager/env)
   ssh remote@server "mkdir -p ~/.config/opencode-manager && umask 077 && cat > ~/.config/opencode-manager/env" <<EOF_ENV
   ADMIN_EMAIL=you@example.com
   ADMIN_PASSWORD=choose-a-strong-password
   INTERNAL_TOKEN=$token
   EOF_ENV
   ```

   Replace the admin email and password with your own.

3. Rebuild `server` first, then the laptop:

   ```bash
   # on server
   sudo nixos-rebuild switch --flake /home/remote/.dotfiles#server
   # on the laptop
   just rebuild
   ```

#### What Nix does on each machine

- **Server (`remote@server`):** `opencode-manager-token` (system service) writes the token into the Manager's database after the container starts, then restarts the container only if the value changed.
- **Client (`roey` home config):** `ocm-login` (user service) runs `ocm login http://server:5003 --name server` with the token on stdin. It retries until the Manager answers, and runs again at each login.

#### Check it

```bash
systemctl --user status ocm-login
ocm status
ocm list
```

To attach to a repo, run `ocm` inside a repo that exists on the Manager, or pick one with `ocm use <repoId|name>`.

#### Notes

- The token is a secret. To rotate it, generate a new value, replace both files, and rebuild. Otherwise the Manager and the clients disagree.
- Every client gets `ocm` from Nix: `extra.ocm = enabled;` in the home config (the `roey` config does this). It installs the pinned `@opencode-manager/ocm-cli` tarball and registers its TUI plugin in `~/.config/opencode/cli.json`. Nothing is installed at runtime.
- To move a local session to `server`, use `/ocm-move` inside OpenCode.

## TODOES

- install a password manager in all devices and configure it properly
- themes for Firefox
- install and configure Neovim
- configure zsh + tmux
- cleanup docker and zsh configurations
- add power profiles for laptop
- get files from Iphone
- Airdrop support(maybe opendrop)
- add encryption to things, make sure the system is VERY secure
- WinKey+v should paste immediately
- secure boot, hard drive encryption
- laptop lid closing doesnt lock and suspend the screen
- stop job for light-locker is running every time systemd is shutting down
- bluetooth is not turned-on on boot

- preload nautils file explorer
- createa a 'just test-vm' command to test the configuration in a fresh vm.
- correcct laptop idle capabilities
- test-vm: make sure pam is not realy working so everybody could do anything
- add support to tmux
- services.syncthing for syncing folders between computers

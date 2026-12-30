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

## OpenChamber over Tailscale

`extra.openchamber` runs [OpenChamber](https://github.com/openchamber/openchamber) as a user service on the laptop and on `server`. Both use the same OpenCode background service as the terminal `opencode`, so sessions started in either place show up in the other. The web UI runs on `server` (HTTPS port 3211, published with Tailscale Serve to the tailnet only); the laptop runs an API-only instance that the server adds as a machine.

Setup, passwords, and diagnostics: `nix/modules/home/ai/openchamber/README.md`.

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

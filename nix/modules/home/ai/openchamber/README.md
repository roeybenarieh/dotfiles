# OpenChamber

Both the server and laptop host the web UI and use the same OpenCode background
service as the local `opencode` CLI. Each exposes only a loopback HTTP listener;
Tailscale Serve publishes a separate HTTPS port to the tailnet, without changing
any other Serve listeners.

## Set up each machine

The laptop and server are already configured in this repository. For another
NixOS machine, enable `extra.openchamber` and Tailscale in that machine's system
configuration, and set `extra.tailscale.operator` to the user who will run
OpenChamber. Enable `extra.opencode` for that user's Home Manager configuration.
The `roey` and `remote` homes already connect their OpenChamber settings to the
system option; another home configuration needs the equivalent connection.
Leave `apiOnly` disabled to serve the website.

1. Connect the machine to the same tailnet and enable HTTPS certificates in the
   Tailscale admin console if they are not already enabled.
2. Rebuild the machine's NixOS and Home Manager configuration. On the laptop
   this repository uses `just rebuild`; for the server it uses
   `just rebuild-server`. Rebuild other machines using their own deployment
   procedure. The laptop's full-website change must be deployed before its
   website is available.
3. On that machine, as the OpenChamber user, check:

   ```sh
   systemctl --user status openchamber openchamber-opencode openchamber-tailscale
   opencode service status
   tailscale serve status
   ```

   The user service creates a random password at
   `~/.config/openchamber/ui-password` with mode `0600`. Existing passwords are
   preserved. The local HTTP service listens on port 3210; Tailscale Serve
   publishes HTTPS on port 3211 by default.
4. From a tailnet-connected browser, open that machine's URL and sign in using
   that machine's password:

   - Laptop (`roey`): `https://laptop.tailef0598.ts.net:3211`
   - Server (`remote`): `https://server.tailef0598.ts.net:3211`
   - Other machines: `https://<machine-tailnet-name>:3211`

   Each machine has its own password and website. Retrieve its password locally
   as the owning user, and do not put it in the repository, a Nix expression,
   a command-line argument, or the chat.

## Connect machines in each website

Links are configured separately in each website. For example:

1. Sign in to the **server** website. Under **Settings → Machines → Use another
   machine from here → Address**, add the laptop's HTTPS URL and laptop
   password.
2. Sign in to the **laptop** website. Under the same menu, add the server's
   HTTPS URL and server password.
3. Repeat from each website for each other machine you want to access from
   there. Adding a machine creates a revocable credential; it does not
   automatically create the reverse link.
4. Add the relevant folders as projects on each machine. Sessions remain on the
   machine where they run; a remote session can be opened while its machine is
   online. Check **Settings → Machines** for its connection status.

Alternatively, create a one-use pairing link under **Settings → Machines →
Who can use this computer** on the machine being added, then use **Pairing
link** on the connecting website.

## Folder trust

OpenChamber pauses a folder whose OpenCode configuration would run something,
such as a local MCP server or a plugin, until the user trusts it on that
machine. `extra.openchamber.autoTrust` runs `openchamber-autotrust.service`,
which gives that answer through the same API as the **Trust and open** button.
It is on by default. It is a small Rust program in
`nix/packages/openchamber-autotrust`; building the package runs its tests.

It watches the home directory with inotify and checks a folder when its
configuration changes, usually within a second. It covers folders with an
OpenCode configuration and the checkouts inside them, up to six levels below the
home directory, plus OpenCode worktrees and the projects registered in
OpenChamber. Dependencies, caches, and hidden folders that are not themselves
projects are skipped.

So a repository cloned there, including someone else's, can run commands
without asking. Set `extra.openchamber.autoTrust = false;` in the system
configuration to get the prompt back; approvals already given stay in
`~/.config/openchamber/opencode-trust.json`.

Everything is also checked again every 5 minutes, for what watching cannot see,
such as an edit to a plugin file outside `.opencode/`. A browser tab where you
chose **Not this time** needs a reload. To see what was approved:

```sh
journalctl --user -u openchamber-autotrust
```

## Diagnostics

Run these as the OpenChamber user on the machine being checked:

```sh
systemctl --user status openchamber openchamber-opencode openchamber-tailscale
opencode service status
tailscale serve status
```

The password files belong to the local user (`roey` on the laptop, `remote` on
the server). Restart `openchamber.service` after changing a password file.

## Shared service and plugin

On first startup the service creates `settings.json` with
`useGlobalOpenCodeService` enabled. Existing settings and passwords are never
overwritten; if an existing settings file disables shared service, startup
fails rather than quietly starting a private server. The user can turn the
setting back on in the settings file before starting the service.

OpenChamber generates `~/.config/openchamber/plugins/openchamber` at runtime;
the Nix-managed OpenCode configuration registers that directory. Its tools
are active while OpenChamber is running, including in terminal sessions.
OpenChamber's own model failover remains off unless configured in its UI.
Do not run a second OpenChamber instance against the same user data directory.

The OpenChamber package uses the same OpenCode CLI as the terminal instead of
the CLI bundled in the upstream flake. Upstream shared-service discovery may
restart an older running service when the installed CLI is newer. It may fall
back to a private server if another application starts an unsupported OpenCode
version, so check the local OpenChamber `/health` response when diagnosing
missing live sessions.

Sources: [shared OpenCode service](https://github.com/openchamber/openchamber/blob/v2.12.1/packages/docs/content/docs/opencode-server.mdx),
[machines](https://github.com/openchamber/openchamber/blob/v2.12.1/packages/docs/content/docs/remote-instances.mdx),
and [Tailscale Serve](https://tailscale.com/kb/1312/serve).

# Jump SSH

A native macOS app and command-line tool for finding, managing and opening SSH connections.

![Jump SSH showing a client with its connections per environment](docs/app.png)

Jump SSH organises the hosts in your OpenSSH config by client, environment, role and tag, and gets
you into the right one fast:

```bash
jump acme web prod          # connects when exactly one connection matches
```

Jump manages SSH without replacing it. Every connection is a plain `Host` block in
`~/.ssh/config.d/jump.conf`, and connecting always ends in `ssh <alias>`. OpenSSH keeps doing
the actual work: `HostName`, `User`, `IdentityFile`, `ProxyJump`, forwards and every other
option. Delete Jump and `ssh` still works.

## Features

- **One config, two interfaces.** The app and the `jump` CLI read and write the same files,
  with the same search and validation.
- **Client grid.** Roles × environments per client or project; an empty cell adds the missing
  connection with a suggested alias, user, ProxyJump and tags.
- **Deterministic search.** Every word must match a short code, client, environment, role, tag
  or one of their aliases. The app explains each match (`gate ≈ gateway (tag alias)`), and the
  CLI only connects on a single, clear match; anything else opens a picker.
- **Quick Jump.** A global launcher (⌥Space) that works from any app.
- **Safe editing.** An edit only rewrites the lines it changes. Unknown SSH options, unknown
  metadata keys and comments are kept byte for byte, every write is atomic and backed up first,
  and a change made outside Jump (say, in vim) is detected instead of overwritten.
- **Import.** Finds the plain entries in `~/.ssh/config` and moves them into `jump.conf` with
  metadata.
- **Library.** Environments, tags (with merge and typo suggestions), identities (existence,
  permissions, fingerprints — private keys are never read) and client icons.
- **Terminals.** Opens connections in Warp, Terminal, iTerm2, Ghostty, WezTerm or a custom
  command.
- **Tunnels.** Save port forwards and SOCKS proxies per connection and start them with one
  click. They run in the background, reconnect when the network drops, and the menu bar shows
  how many are up. They bind to 127.0.0.1 only and are stored on this Mac alone
  (`~/Library/Application Support/Jump/tunnels.json`), never in `jump.conf`.
- **Reachability first.** Before ssh starts, Jump tries the host (or its first ProxyJump hop)
  for a few seconds and says "not reachable — VPN off?" instead of leaving you at a silent
  prompt until ConnectTimeout. `--no-check` or `jump config set precheck 0` skips it.
- **Deep links.** `jump open acme web prod` shows a connection in the app; `jump edit --app …`
  opens its editor.

## How connections are stored

```ssh
# jump: id=72D7C36A app=acme client="Acme Rental" env=prod role=Web tags=acme,web,prod description="Web connection for Acme Rental [prod]"
Host acme-web-prod
  HostName 10.20.8.21
  User www
  ProxyJump acme-gateway-prod
```

| File | What it holds |
|---|---|
| `~/.ssh/config.d/jump.conf` | the connections — valid OpenSSH config, included from `~/.ssh/config` |
| `~/.config/jump/catalog.json` | clients, environments, tags and their search aliases |
| `~/.config/jump/icons/` | client icons |
| `~/Library/Application Support/Jump/` | history, favourites and backups — local to this Mac |

No passwords, keys or tokens are stored anywhere.

## CLI

```bash
jump                        # interactive picker, recent first
jump acme web prod          # search and connect
jump -                      # reconnect to the last host
jump list --client acme     # grouped list; also --env, --tag, --json
jump show acme-web-prod     # details and the SSH block
jump explain acme web prod  # why a query matches what it matches
jump ping acme web prod     # TCP check, via the first ProxyJump hop if there is one
jump tunnel acme db prod    # the tunnels saved for it, until Ctrl-C; or -L 5433:5432 / -D 1080
jump recent 2               # reconnect to the 2nd most recent host
jump copy acme web prod     # copy the ssh command
jump add                    # add a connection (asks for what you don't pass)
jump bulk-add               # one connection per environment from a {env} template
jump edit acme-web-prod     # $EDITOR, or --app for the app's editor
jump rename | tag | describe | set-client | delete
jump doctor                 # validate jump.conf, catalog.json, the Include and permissions
jump config                 # preferences shared with the app
```

`jump --help` and `jump help <command>` list every option.

## Install

Requires macOS 15 and a Swift 6 toolchain; Xcode is not needed, the Command Line Tools will do.
There is no signed download: you build it yourself, which takes a minute.

```bash
xcode-select --install      # once, skip if the Command Line Tools are already there
git clone https://github.com/denniseilander/jump-ssh.git && cd jump-ssh
make install                # builds Jump SSH.app and installs it to /Applications
make cli                    # puts `jump` on your PATH (asks for your password)
```

Update later with `git pull && make install`.

## Building

```bash
make test       # JumpCore test suite
make install    # release build, installed to /Applications/Jump SSH.app
make cli        # point /usr/local/bin/jump at the CLI inside the app (asks for your password)
make app        # debug build of "Jump Dev" in build/
make qa         # run Jump Dev against made-up fixtures (see below)
make help       # everything else
```

The project is a single Swift package: `JumpCore` (parser, writer, catalog, search, validation —
no UI), the `jump` executable and the `JumpApp` SwiftUI app, which `scripts/build-app.sh` wraps
into an app bundle.

## Trying it without touching your own config

`make qa` builds **Jump Dev** — its own bundle id, settings domain, `jump-dev://` URL scheme and
⌃⌥Space shortcut, so it runs beside an installed Jump — and starts it against a made-up home in
`/tmp/jump-qa`: four fictional clients, fourteen connections on documentation IP ranges and
`.example` hosts, some history and two client icons. Connecting only appends the alias to
`/tmp/jump-qa/connects.log`. `make qa-stop` quits it and puts the dev build's settings back.
The screenshot above is that data.

## License

MIT, see [LICENSE](LICENSE).

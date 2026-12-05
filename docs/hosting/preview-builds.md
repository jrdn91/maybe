# Preview builds of pull requests

Run any pull request or branch next to the production app, on its own
subdomain such as `https://pr-42.preview.example.com`, while production keeps
running untouched. Previews reuse production's Postgres and Redis containers
instead of starting their own, and Nginx Proxy Manager (NPM) routes every
preview subdomain with a single proxy host that you set up once.

```
                         ┌──────────── maybe_previews network ────────────┐
 *.preview.example.com → │ Nginx Proxy Manager → maybe-pr-42-web:3000     │
                         │                     → maybe-feature-x-web:3000 │
                         └────────────────────────────────────────────────┘
                                         │ (also on maybe_maybe_net)
                         production: web, worker, db ◄─┘, redis
```

Each preview is a separate compose project (`maybe-pr-42`) with its own
`web` and `worker` containers built from that branch. `bin/preview` does the
building, database setup and cleanup.

## Data: a copy by default

By default a preview gets **its own copy of the production database**, in
the same Postgres container (`maybe_pr_42`), made when the preview starts.
You test against your real accounts and transactions, but nothing you click
in a preview changes production, and a PR's migrations run only on the copy.
`bin/preview reset-db 42` refreshes the copy.

`--shared-db` instead points the preview at the production database itself.
Use it only for UI-only changes you want to see against live data:

- Anything you do in the preview (editing, deleting, syncing) happens to your
  real data.
- The preview never runs migrations (`SKIP_DB_PREPARE=1`), and `bin/preview`
  refuses `--shared-db` for a branch that changes `db/migrate` or
  `db/schema.rb`, since its code would expect a schema production doesn't
  have.
- It runs no worker, so background jobs it queues (syncs, imports, AI) wait
  in its Redis database and don't run.

Other things previews share or don't:

| | Preview |
|---|---|
| Postgres server | production's `db` container |
| Database | copy `maybe_<name>` (default) or production (`--shared-db`) |
| Redis | production's `redis` container, its own database number (2-15) |
| `SECRET_KEY_BASE`, API keys | from production's `.env` |
| Uploaded files | empty volume of its own |
| Email | off |
| Plaid Link | won't work: the preview's URL isn't an allowed redirect URI |

Up to 14 previews can run at once (one per free Redis database). Each costs
roughly 1 GB of RAM and a database copy's worth of disk.

## One-time setup

All on the server, in the production checkout (`~/maybe`).

### 1. Domain

Pick a parent domain for previews, e.g. `preview.example.com`, and point a
wildcard DNS record at the server:

```
*.preview.example.com   A   <server IP>
```

(or a `CNAME` to the name your other apps already use). For a LAN-only
setup, add the wildcard in your local DNS (Pi-hole, AdGuard, router) instead.

In `.env`:

```bash
PREVIEW_DOMAIN=preview.example.com
```

### 2. Pull the new scripts

```bash
git pull
docker compose up -d --build   # picks up the entrypoint change
```

### 3. Put Nginx Proxy Manager on the preview network

Create the network and add it to NPM's own compose file:

```bash
docker network create maybe_previews
```

```yaml
# NPM's docker-compose.yml
services:
  app:                       # your NPM service name
    # ...existing settings...
    networks:
      - default
      - maybe_previews

networks:
  maybe_previews:
    external: true
```

Then `docker compose up -d` in NPM's folder. NPM must run on a Docker network
(not `network_mode: host`) so it can find containers by name.

### 4. Add one wildcard proxy host in NPM

**Hosts → Proxy Hosts → Add Proxy Host:**

- **Details**
  - Domain Names: `*.preview.example.com`
  - Scheme: `http`, Forward Hostname: `maybe-preview-placeholder`,
    Forward Port: `3000` (the real host is chosen per request below)
  - Turn on **Websockets Support** (live page updates use them) and
    **Block Common Exploits**
- **SSL**: request a new certificate for `*.preview.example.com`. A wildcard
  certificate needs **Use a DNS Challenge** with your DNS provider's API
  token. Turn on **Force SSL** and **HTTP/2**.
- **Advanced** → Custom Nginx Configuration:

  ```nginx
  # Docker's DNS, so new preview containers resolve without an NPM restart.
  resolver 127.0.0.11 valid=10s ipv6=off;

  # pr-42.preview.example.com -> maybe-pr-42-web
  if ($host ~* "^([a-z0-9-]+)\.") {
    set $server "maybe-$1-web";
  }

  client_max_body_size 100m;
  ```

Save. A subdomain with no running preview answers `502 Bad Gateway`.

To protect previews beyond the app's own login, attach an NPM **Access
List** to this proxy host (e.g. allow only your LAN or require a password).

### 5. Try it

```bash
bin/preview up 42                 # a pull request, by number
bin/preview up feature/new-chart  # or any branch on origin
bin/preview list
```

The first build of a branch takes several minutes, mostly installing gems
and compiling assets; later builds reuse Docker's cache and are faster. Then open
`https://pr-42.preview.example.com` (or `https://feature-new-chart.preview...`)
and sign in with your normal account (it's in the copied data).

## Commands

```bash
bin/preview up <PR number|branch>              # build and start, or update to the latest commit
bin/preview up <PR number|branch> --shared-db  # use the production database (see above)
bin/preview logs <PR number|branch>            # follow its logs
bin/preview reset-db <PR number|branch>        # re-copy production data into it
bin/preview down <PR number|branch>            # stop it, delete its database copy and image
bin/preview list                               # what's running
```

Previews are named `pr-<number>` for PRs and a slug of the branch name for
branches. Containers are `maybe-<name>-web` / `-worker`, the database is
`maybe_<name>`.

## Automatic previews for every open PR

There are two ways to start and stop previews automatically. Use one, not
both.

- **GitHub Actions (recommended).** `.github/workflows/preview.yml` runs when
  a PR is opened, reopened, pushed to or closed, and tells the server
  exactly which preview to build or remove. Builds start within seconds,
  the PR shows the build log, and nothing on the server polls.
- **A timer on the server.** `bin/preview sync` checks GitHub every 2
  minutes and matches previews to the open PRs. No Tailscale or SSH setup,
  but changes take up to 2 minutes to be picked up.

Either way, only PRs whose branch is in this repo get a preview (never
forks), and the PR gets a **preview** check whose **Details** link opens
`https://pr-<N>.<PREVIEW_DOMAIN>` once it's up.

### Memory

Each preview runs a web and a worker container, roughly 1 GB together, and
building one briefly uses more. With `PREVIEW_MAX=3` (the default) that's
about 3 GB on top of production; check `free -h` and set `PREVIEW_MAX` in
`.env` to fit. With Actions, a PR opened while the limit is reached gets a
failed preview check saying so; close a PR (or `bin/preview down <N>`) and
push again. The timer instead builds the most recently updated PRs.

## Option A: GitHub Actions over Tailscale

How it works: the workflow runs on GitHub's own runners (the PR's code never
runs there). It joins your tailnet as a short-lived device tagged `tag:ci`,
SSHes to the server with a key that can only run `bin/preview remote`, and
asks for `up <N>` or `down <N>`. The server refuses anything else from that
key. The SSH session stays open while the preview builds, so the build log
and its success or failure show up in the PR's checks. Nothing is exposed to
the internet; the tailnet ACL lets CI devices reach only SSH on the server.

### 1. Tailscale: tag, access rule, and identity for GitHub

In the Tailscale admin console:

1. **Access controls**: add the tag and a rule letting it reach only SSH on
   the server. Assuming the server is tagged `tag:server` (or use its
   hostname/IP instead):

   ```jsonc
   "tagOwners": {
     "tag:ci": ["autogroup:admin"],
   },
   "grants": [
     { "src": ["tag:ci"], "dst": ["tag:server"], "ip": ["tcp:22"] },
   ],
   ```

   If your policy still uses the default "allow all" rule, `tag:ci` devices
   can reach everything; replace that rule with explicit ones to limit them.
2. **Settings → Trust credentials → Credential → OpenID Connect**: issuer
   GitHub (`https://token.actions.githubusercontent.com`), subject
   `repo:jrdn91@1076459/maybe@1482866446:pull_request` (GitHub's subject for
   workflows run by pull requests in this repo; it includes the account and
   repo IDs, and a failed login shows the exact value Tailscale received on
   the credential's page), scope **Auth Keys: Write** with tag
   `tag:ci`. Copy the **Client ID** and **Audience**; they aren't secret.
   (An OAuth client with the same scope and tag works too: put its secret
   in an `oauth-secret` input instead of `audience` in the workflow.)

### 2. Server: an SSH key that can only run previews

On the server, as the user that runs Docker (in the `docker` group):

```bash
ssh-keygen -t ed25519 -N "" -C maybe-preview-ci -f ~/maybe-preview-ci
echo "command=\"$HOME/maybe/bin/preview remote\",restrict $(cat ~/maybe-preview-ci.pub)" >> ~/.ssh/authorized_keys
ssh-keyscan -t ed25519 <server tailnet name> 2>/dev/null   # copy this line for step 3
```

`restrict` turns off port forwarding, terminals and agent forwarding for
that key, and `command=` means it can only run `bin/preview remote`, which
accepts nothing but `up <number>` and `down <number>`. The server's SSH
daemon must listen on the tailnet address (the default, all addresses, is
fine).

Check it from another tailnet machine:

```bash
ssh -i ~/maybe-preview-ci <user>@<server tailnet name> "logs 1"   # should be refused
```

### 3. GitHub: secrets and a variable

In the repo: **Settings → Secrets and variables → Actions**.

Secrets:

| Name | Value |
|---|---|
| `TS_OAUTH_CLIENT_ID` | Client ID from Tailscale step 2 |
| `TS_AUDIENCE` | Audience from Tailscale step 2 |
| `PREVIEW_SSH_HOST` | Server's tailnet name (e.g. `homeserver`) or 100.x IP |
| `PREVIEW_SSH_USER` | The server user from step 2 |
| `PREVIEW_SSH_KEY` | Contents of `~/maybe-preview-ci` (the private key) |
| `PREVIEW_SSH_KNOWN_HOSTS` | The `ssh-keyscan` line from step 2 |

Variable (Variables tab): `PREVIEW_DOMAIN` = your preview domain, e.g.
`preview.apps.example.com`. The workflow stays off until this is set.

Then delete the private key from the server (`rm ~/maybe-preview-ci`); the
`.pub` line in `authorized_keys` is all the server needs.

### 4. Try it

Push a commit to an open PR. Its checks show **Preview / Deploy preview**
with the build log. When it's done, a comment on the PR links to the preview
(updated on each push), and a **preview** check with a Details link appears
in the checks list. Closing the PR runs **Remove preview**.

For PRs that were already open before you set this up, push a commit or
close and reopen them, or start them by hand with `bin/preview up <N>`.

## Option B: a timer on the server

`bin/preview sync`:

- builds a preview for each open PR from this repo, most recently updated
  first, up to `PREVIEW_MAX`,
- rebuilds it when new commits are pushed,
- removes it when the PR is closed or merged (or falls outside the limit),
  before building anything new, so memory is freed first,
- doesn't retry a commit that failed to build until a new one is pushed.

Previews you started by hand from a branch name are left alone. To build
only PRs you opt in, set `PREVIEW_LABEL=preview` in `.env` and add that label
to a PR (create it once under Issues → Labels).

For the preview check on PRs, sync needs a token: GitHub → Settings →
Developer settings → Fine-grained tokens, repository access `jrdn91/maybe`
only, permissions **Commit statuses: Read and write** and **Pull requests:
Read**, saved in `.env` as `PREVIEW_GITHUB_TOKEN`. Without it sync still
works for a public repo, just without the check.

### Run sync every 2 minutes

Install `jq` (`sudo apt install jq`), then add a systemd timer:

```ini
# /etc/systemd/system/maybe-preview-sync.service
[Unit]
Description=Sync Maybe preview builds with open PRs

[Service]
Type=oneshot
User=<your user>
WorkingDirectory=/home/<your user>/maybe
ExecStart=/home/<your user>/maybe/bin/preview sync
```

```ini
# /etc/systemd/system/maybe-preview-sync.timer
[Unit]
Description=Sync Maybe preview builds every 2 minutes

[Timer]
OnBootSec=2min
OnUnitActiveSec=2min

[Install]
WantedBy=timers.target
```

```bash
sudo systemctl daemon-reload
sudo systemctl enable --now maybe-preview-sync.timer
journalctl -u maybe-preview-sync -f     # watch it build
```

The user needs to be in the `docker` group. A cron line
(`*/2 * * * * cd ~/maybe && bin/preview sync >> ~/preview-sync.log 2>&1`)
works too. Runs never overlap: a sync that starts while another is building
exits straight away.

Not used: a self-hosted Actions runner on the server, because on a public
repo it would let pull requests run code there, and a public webhook
endpoint, which would expose the server to the internet.

## Settings (in `.env`)

| Variable | Default | |
|---|---|---|
| `PREVIEW_DOMAIN` | (required) | Parent domain, e.g. `preview.example.com` |
| `PREVIEW_LABEL` | (empty: every open PR) | Timer only: build only PRs with this label |
| `PREVIEW_MAX` | `3` | Most PR previews running at once |
| `PREVIEW_APP_NETWORK` | `<COMPOSE_PROJECT_NAME>_maybe_net` | Production's network (`docker network ls`) |
| `PREVIEW_PROXY_NETWORK` | `maybe_previews` | Network shared with NPM |
| `PREVIEW_GITHUB_TOKEN` | (empty) | Timer only: shows the preview check on PRs; needed for a private repo |

## Troubleshooting

- **502 Bad Gateway**: the preview isn't running or is still starting
  (`bin/preview logs 42`), or NPM isn't on `maybe_previews`
  (`docker network inspect maybe_previews` should list both).
- **Redirect loop or "insecure" cookies**: previews assume HTTPS. Make sure
  NPM serves them with a certificate and **Force SSL**.
- **Build fails**: `bin/preview up 42` shows Docker's error; fix the branch
  and run it again (or push, if `sync` is running).
- **Disk filling up**: `bin/preview list`, then `down` the ones you're done
  with. `docker system df` shows what Docker is using.

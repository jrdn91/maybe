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

The first build of a branch takes several minutes. Then open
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

## Automatic previews for labelled PRs (optional)

`bin/preview sync` looks at the repo's open pull requests and:

- builds a preview for each one labelled **`preview`** whose branch is in
  this repo (never forks),
- rebuilds it when new commits are pushed,
- removes it when the PR is closed or merged, or the label is removed.

Previews you started by hand from a branch name are left alone.

It needs `jq` (`sudo apt install jq`). It talks to the GitHub API without a
token, which is enough for a public repo checked every few minutes; set
`PREVIEW_GITHUB_TOKEN` in `.env` (a fine-grained token with read access to
pull requests) if the repo is private.

Create the `preview` label once on GitHub (Issues → Labels → New label), then
run sync every 2 minutes with a systemd timer:

```ini
# /etc/systemd/system/maybe-preview-sync.service
[Unit]
Description=Sync Maybe preview builds with labelled PRs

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

This polls GitHub from the server, so nothing on your network has to be
reachable from the internet, and no GitHub Actions runner is needed. (A
self-hosted runner is the alternative, but on a public repo it would let
pull requests run code on your server.)

## Settings (in `.env`)

| Variable | Default | |
|---|---|---|
| `PREVIEW_DOMAIN` | (required) | Parent domain, e.g. `preview.example.com` |
| `PREVIEW_LABEL` | `preview` | PR label `sync` looks for |
| `PREVIEW_APP_NETWORK` | `<COMPOSE_PROJECT_NAME>_maybe_net` | Production's network (`docker network ls`) |
| `PREVIEW_PROXY_NETWORK` | `maybe_previews` | Network shared with NPM |
| `PREVIEW_GITHUB_TOKEN` | (empty) | Only for a private repo or rate limits |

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

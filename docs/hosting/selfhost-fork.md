# Self-hosting this fork

Upstream Maybe (`maybe-finance/maybe`) is archived, so its published Docker
image will never change. This fork runs from its own source instead:
`compose.selfhost.yml` builds the image from this repo, so code changes here
are what the server runs.

## Requirements

- A machine with Docker Engine and the Docker Compose plugin
  (`docker compose version` should work). Linux x86_64 or arm64 both work.
- Roughly 2 GB RAM free and a few GB of disk for images and data.

## First-time setup

```bash
git clone https://github.com/jrdn91/maybe.git
cd maybe
cp .env.selfhost.example .env
```

Fill in `.env`. At minimum:

```bash
# paste each output into .env
openssl rand -hex 64   # SECRET_KEY_BASE
openssl rand -hex 24   # POSTGRES_PASSWORD
```

Then build and start (the first build takes several minutes):

```bash
docker compose up -d --build
docker compose ps
```

Open `http://<server-ip>:3000` and use **Create your account**.

> `SECRET_KEY_BASE` encrypts data in the database. Keep a copy of `.env`
> somewhere safe (password manager): losing it makes encrypted fields
> unreadable even if you still have the database.

## Connecting banks with Plaid (optional)

Set `PLAID_CLIENT_ID`, `PLAID_SECRET` and `PLAID_ENV` in `.env` (keys are at
https://dashboard.plaid.com/developers/keys; the secret must match the
environment), then recreate the app containers:

```bash
docker compose up -d
```

When adding an account, a "Link account" option then opens Plaid Link.
Enable the Transactions, Liabilities and Investments products and the US and
Canada countries in Plaid, as the app requests all of them.

Notes:

- `sandbox` uses Plaid's test banks (user `user_good`, password `pass_good`).
- New transactions sync automatically only when Plaid's webhooks can reach
  the server (see "Plaid webhooks through Cloudflare Tunnel" below);
  otherwise trigger a sync from the account.
- Outside Sandbox, Plaid requires the app to be served over HTTPS. The app
  sends `https://<your-domain>/accounts` as the redirect URI, so:
  - serve the app on a domain with a TLS certificate (see "HTTPS with a
    domain" below), and
  - add `https://<your-domain>/accounts` under **Allowed redirect URIs** in
    the Plaid dashboard (Developers → API).
- Plaid sends webhooks to `https://<your-domain>/webhooks/plaid`, or to
  `PLAID_WEBHOOKS_BASE_URL` + `/webhooks/plaid` when that is set.

### Plaid webhooks through Cloudflare Tunnel

If the app is only reachable privately (e.g. over Tailscale), Plaid's
webhooks can't get in. A Cloudflare Tunnel can publish just the webhook path
on a subdomain of your own Cloudflare domain, with Cloudflare's certificate,
while the app itself stays private. No router ports are opened: `cloudflared`
connects out to Cloudflare. Webhooks are signed by Plaid and the app rejects
any it can't verify.

Use a **new subdomain** (e.g. `plaid-hooks.yourdomain.com`), not the one you
open Maybe on. A tunnel takes over its hostname's DNS record, so putting it on
the main hostname would make that hostname public and stop it pointing at your
private address. Nginx Proxy Manager and your existing hostname are untouched.

1. **Create the tunnel.** In the Cloudflare dashboard go to Zero Trust →
   Networks → Tunnels → Create a tunnel → Cloudflared. Name it (e.g.
   `maybe-plaid`) and copy the token from the Docker install command (the
   long string after `--token`). You don't need to run that command.
2. **Publish only the webhook path.** On the tunnel's Public Hostname tab,
   add a hostname:
   - Subdomain `plaid-hooks`, domain `yourdomain.com`
   - Path `^/webhooks/plaid$`
   - Service type `HTTP`, URL `web:3000`

   Requests to any other path get the tunnel's 404 and never reach the app.
   If step 4's first check returns 404 too, change the path to
   `webhooks/plaid` (no anchors or leading slash).
   Cloudflare creates the DNS record and certificate for the subdomain.
3. **Start `cloudflared`.** In `.env`:

   ```bash
   CLOUDFLARE_TUNNEL_TOKEN=<token from step 1>
   COMPOSE_PROFILES=plaid-tunnel
   PLAID_WEBHOOKS_BASE_URL=https://plaid-hooks.yourdomain.com
   ```

   Then run `docker compose up -d`. The tunnel should show as Healthy in
   the dashboard within a minute.
4. **Check it from anywhere:**

   ```bash
   curl -i -X POST https://plaid-hooks.yourdomain.com/webhooks/plaid
   curl -i https://plaid-hooks.yourdomain.com/
   ```

   The first should be a `400` with `Invalid webhook`. That means the request
   reached Maybe and was rejected for having no Plaid signature, which is
   what you want. The second should be a `404` from the tunnel.
5. **Point banks you already linked at the new URL** (banks linked from now
   on use it automatically):

   ```bash
   docker compose exec web bin/rails plaid:update_webhooks
   ```

   Plaid then sends a confirmation webhook for each bank.
   `docker compose logs web | grep "webhook URL confirmed"` showing a line per
   bank confirms the whole path works.

To turn it off, remove `COMPOSE_PROFILES=plaid-tunnel` from `.env`, run
`docker compose stop cloudflared`, and delete the tunnel in the dashboard.

## Logos (optional)

Bank, merchant and stock ticker logos come from [logo.dev](https://logo.dev)
when `LOGO_DEV_PUBLISHABLE_KEY` is set in `.env` to its publishable key
(`pk_...`). That key is meant to be public (it ends up in image URLs), so
don't use the secret key here. Without it, bank and merchant logos come from
Google's favicon service and holdings show the ticker's initials. Apply with
`docker compose up -d`.

## AI with a local model (Ollama, optional)

The AI features (the chat assistant, and the "auto-categorize" and
"auto-detect merchants" rule actions) can run on a model served by
[Ollama](https://ollama.com) on the same machine, instead of OpenAI. Your
financial data then never leaves the server.

1. Install Ollama on the host and pull a model that supports tool calling
   (filter by "Tools" at https://ollama.com/search), e.g.
   `ollama pull qwen3.5:4b`. Pick one whose download is smaller than your
   GPU's memory.
2. Give it an ~8K context and let containers reach it: in
   `sudo systemctl edit ollama` (or
   `/etc/systemd/system/ollama.service.d/override.conf`):

   ```
   [Service]
   Environment="OLLAMA_CONTEXT_LENGTH=8192"
   Environment="OLLAMA_HOST=0.0.0.0:11434"
   ```

   then `sudo systemctl daemon-reload && sudo systemctl restart ollama`.
3. Firewall port 11434 so only the app's Docker network can reach it, e.g.
   with ufw (default deny incoming) and the subnet in `APP_NETWORK_SUBNET`:

   ```bash
   sudo ufw allow from <APP_NETWORK_SUBNET> to any port 11434 proto tcp
   ```

   Ollama has no authentication, so don't leave it open to your network.
4. In `.env`:

   ```bash
   OLLAMA_URL=http://host.docker.internal:11434
   OLLAMA_MODEL=qwen3.5:4b
   ```

   and apply with `docker compose up -d`. Then enable AI from the chat
   sidebar (each user opts in once).

Notes:

- When both Ollama and `OPENAI_ACCESS_TOKEN` are set, Ollama is used.
- Ollama keeps no conversation state, so each chat message carries the last
  few messages of the conversation (trimmed to fit a small context).
- `OLLAMA_CHAT_THINKING=true` lets models with a "thinking" mode reason before
  answering in chat: often better answers, but slower and using more of the
  context. Categorization and merchant detection always run without it.
- Small models are noticeably weaker than OpenAI's at multi-step questions.
  Questions that page through many transactions (e.g. "recategorize all of
  this year's brewery transactions") need more context than 8192 tokens; use
  `OLLAMA_CONTEXT_LENGTH=16384` or more if the server has the memory, or ask
  about a shorter date range.
  Categorization and merchant detection are simpler and work well.
- Rules that use AI run after every account sync, so new transactions are
  sent to the model automatically.

## Deploying changes

Make changes on your dev machine, commit and push, then on the server:

```bash
cd ~/maybe
git pull
docker compose up -d --build
```

Database migrations run automatically when the `web` container starts.
`bin/deploy` does the same (pull, rebuild, restart, wait until it's up).

To have GitHub do this on its own every time a PR is merged into `main`,
see [auto-deploy.md](auto-deploy.md).

If `docker compose up` reports that the network `maybe_maybe_net` needs to be
recreated (for example after changing `APP_NETWORK_SUBNET`), run
`docker compose down` and then `docker compose up -d`. Your data is kept: it
lives in volumes, and `down` without `-v` doesn't remove them.

## Preview builds of pull requests

To try a pull request or branch on the server before merging it, next to
production and on its own subdomain (e.g. `https://pr-42.preview.example.com`),
see [preview-builds.md](preview-builds.md).

## Backups

The data lives in Docker volumes (`maybe_postgres-data`, `maybe_app-storage`).
Dump the database regularly, e.g. from cron:

```bash
cd ~/maybe && docker compose exec -T db \
  sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' \
  > ~/maybe-backups/maybe-$(date +%F).dump
```

Restore into an empty database:

```bash
docker compose exec -T db \
  sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' \
  < ~/maybe-backups/maybe-YYYY-MM-DD.dump
```

## Useful commands

```bash
docker compose logs -f web worker   # follow app logs
docker compose restart web worker   # restart the app
docker compose down                 # stop (data is kept)
```

`docker compose down -v` deletes the volumes, and with them **all your data**.

## HTTPS with a domain

Put a reverse proxy in front of the app (Caddy, nginx, Traefik, or a
Cloudflare Tunnel) that holds the certificate and forwards to the app on
port 3000. In `.env`:

```bash
APP_DOMAIN=maybe.example.com
APP_BIND=127.0.0.1        # only the proxy on this machine talks to the app
RAILS_ASSUME_SSL=true     # the proxy terminates TLS
RAILS_FORCE_SSL=true      # redirect http to https, secure cookies
```

The proxy must pass the original `Host` header and set
`X-Forwarded-Proto: https` (Caddy and most proxies do this by default).
Then `docker compose up -d` to apply.

A minimal Caddyfile, which also obtains the certificate automatically:

```
maybe.example.com {
    reverse_proxy 127.0.0.1:3000
}
```

## Access from outside your home

Never port-forward port 3000 itself: it's plain HTTP. If you expose the app
publicly, expose only the HTTPS proxy, and keep the app's own login strong.
A VPN such as Tailscale or WireGuard is the safer option if you don't need
Plaid webhooks.

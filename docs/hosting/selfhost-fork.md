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

## Deploying changes

Make changes on your dev machine, commit and push, then on the server:

```bash
cd ~/maybe
git pull
docker compose up -d --build
```

Database migrations run automatically when the `web` container starts.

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

## Access from outside your home

The app is plain HTTP on port 3000. Don't port-forward it to the internet.
Prefer a VPN such as Tailscale or WireGuard. If you put it behind a reverse
proxy with HTTPS, set `APP_BIND=127.0.0.1` and `RAILS_FORCE_SSL` /
`RAILS_ASSUME_SSL` to `true` in `.env`.

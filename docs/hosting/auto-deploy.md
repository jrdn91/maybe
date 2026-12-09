# Deploy automatically when a PR is merged

`.github/workflows/deploy.yml` updates the app on the server every time
something lands on `main` (a merged pull request or a direct push). It does
what you would do by hand:

```bash
cd ~/maybe && git pull && docker compose up -d --build
```

and then waits until the app answers its health check, so a deploy that
breaks the app shows up as a failed run in the repo's **Actions** tab.

It uses the same path into the server as
[preview builds](preview-builds.md#option-a-github-actions-over-tailscale):
the workflow runs on GitHub's own runners, joins your tailnet as a
short-lived `tag:ci` device, and SSHes to the server with the key that can
only run `bin/preview remote`. That command now also accepts `deploy`, which
runs `bin/deploy` in the production checkout. Nothing is exposed to the
internet and no GitHub runner is installed on the server.

## What a deploy does

`bin/deploy`, run in `~/maybe` on the server:

1. Refuses to run if the checkout isn't on `main` or has uncommitted changes
   to tracked files (`.env` and other ignored files are fine), so it never
   throws away edits you made on the server.
2. `git fetch` and a fast-forward to `origin/main`.
3. `docker compose up -d --build`: builds the new image first, then restarts
   `web` and `worker`. If the build fails, the running app is left as it was.
4. Migrations run when `web` starts (as always).
5. Waits up to 5 minutes for `/up` to answer, then removes the old image.

Deploys and preview builds share a lock, so they never build at the same
time; a merge while a deploy is running waits for it (on the server and in
the workflow). You can also run `bin/deploy` by hand, or press **Run
workflow** on the Deploy workflow in the Actions tab.

## One-time setup

If you haven't set up preview builds over GitHub Actions, do steps 1 to 3 of
[Option A](preview-builds.md#option-a-github-actions-over-tailscale) first
(Tailscale tag and rule, the restricted SSH key, and the GitHub secrets). You
don't need the preview domain or Nginx Proxy Manager for deploys.

### 1. Pull this change on the server once

The forced command only learns `deploy` once the server has the new
`bin/preview`, so update by hand one last time:

```bash
cd ~/maybe
git switch main
git pull
docker compose up -d --build
```

### 2. Let pushes to main join the tailnet

The Tailscale credential from the preview setup only trusts workflows run by
pull requests (subject `repo:jrdn91/maybe:pull_request`). A workflow run by a
push to `main` has the subject `repo:jrdn91/maybe:ref:refs/heads/main`.

In the Tailscale admin console, **Settings → Trust credentials**, add a second
OpenID Connect credential just like the first: issuer GitHub
(`https://token.actions.githubusercontent.com`), subject
`repo:jrdn91/maybe:ref:refs/heads/main`, scope **Auth Keys: Write** with tag
`tag:ci`. Then add two more repository secrets in GitHub (**Settings →
Secrets and variables → Actions**):

| Name | Value |
|---|---|
| `TS_DEPLOY_OAUTH_CLIENT_ID` | Client ID of the new credential |
| `TS_DEPLOY_AUDIENCE` | Audience of the new credential |

(If you'd rather keep one credential, give it a subject that matches both,
e.g. `repo:jrdn91/maybe:*`, and skip these two secrets; the workflow falls
back to `TS_OAUTH_CLIENT_ID` and `TS_AUDIENCE`.)

### 3. Turn it on

In the same settings page, on the **Variables** tab, add `AUTO_DEPLOY` with
the value `true`. The workflow does nothing until this is set, and setting it
to anything else turns auto-deploy off again.

### 4. Try it

Open **Actions → Deploy → Run workflow** (branch `main`). The run's log
shows the commits being deployed, the build, and `deployed <commit>` at the
end. From then on, every merged PR deploys on its own.

## Troubleshooting

- **"refused: 'deploy'"**: the server still has the old `bin/preview`; do
  step 1.
- **"the checkout is on '...', not main"** or **"uncommitted changes"**: on
  the server, `cd ~/maybe && git status`, then switch back to `main` or
  commit/discard the changes.
- **Tailscale step fails with an authentication error**: the credential's
  subject doesn't match pushes to `main` (step 2).
- **"isn't answering"**: the new version started but its health check
  failed. `docker compose logs --tail 100 web` on the server shows why. To
  roll back, press **Revert** on the merged PR in GitHub and merge the
  revert; that deploys the previous code.

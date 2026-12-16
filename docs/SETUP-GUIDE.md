# How our servers are set up

How the DX test and staging server and the central monitoring server were set up in November 2026, and how to set up another project (AIDA, TGF, Website, ...) the same way.

This page is the overview and the checklists. The details are in each repo's README: [infra.dx](../README.md) and [monitoring](https://github.com/zimmerman-team/monitoring).

## The picture

```
internet ──▶ project server (only 22, 80 and 443 open)
               nginx ──▶ 127.0.0.1:<port> ──▶ app containers ──▶ databases (no port)
               one compose project per environment: dx-test, dx-staging
               Alloy agent ──HTTPS──▶ monitoring server (Grafana, Loki, Prometheus) ──▶ Slack
```

| Where | What it holds | DX example |
|---|---|---|
| Each app repo | `Dockerfile`, `Makefile`, `.env.example`, and a workflow that builds the image | dx.server |
| One infra repo per project | Which image tag runs in each environment, and how the services run together: `compose.yaml`, one `versions.<env>.env` per environment, `.env.example`, `Makefile`, deploy workflows, setup scripts | infra.dx |
| Each project server | Docker, a `deploy` user, env files and keys in `/opt/<project>`, nginx with HTTPS, a GitHub runner, the monitoring agent | dx-staging (test and staging) |
| One monitoring server for all projects | Grafana, Loki and Prometheus behind nginx, alerts to Slack | monitoring.staging.nyuki.io |

## The rules

The old DX servers published MongoDB to the internet without a password, and ransom bots wiped it. Most of these rules come from that.

- **Only nginx is reachable.** Compose publishes every port on `127.0.0.1`, and databases get no port at all. Docker's published ports skip ufw, so a firewall alone doesn't protect them.
- **SSH by key only. The firewall lets in 22, 80 and 443.**
- **New random secrets for every environment** (`openssl rand -hex 24`), never the example values.
- **Secrets stay out of git and out of images.** Env files live in `/opt/<project>` with `chmod 600`; only `.env.example` is committed. Key files are mounted read-only.
- **Servers never build.** CI builds each image once and tags it with the commit SHA. Deploying means changing a tag in a versions file; rolling back means restoring the old one.
- **One compose project per environment** (`-p dx-<env>`). Environments can share a server without touching each other; only their host ports differ.
- **Database images are pinned** (`mongo:7.0`, `redis:8.2`). Raise them only after a backup: a database can't start on data written by a newer version.
- **Apps log to stdout.** Docker keeps and rotates the logs, and the agent ships them.
- **The same `make` commands everywhere.** Run `make help` in any repo. On a server, add `ENV=<env> ENV_DIR=/opt/<project>`.
- **System steps run as root, everything else as `deploy`.** Being in the `docker` group is effectively root, so `deploy` gets no other rights.

## How a change reaches a server

1. Someone pushes to an app repo. Its `image.yaml` workflow builds the image, tags it with the commit SHA, and pushes it to `ghcr.io/zimmerman-team/<image>`.
2. The workflow then runs the infra repo's `update-tag` workflow. Every environment whose versions file follows that branch gets the new tag, committed to `main`.
3. The `deploy` workflow runs on the server's self-hosted runner. `make start ENV=<env>` pulls the new tag and restarts what changed.
4. Production follows no branch. To release, open a PR that copies staging's tags into `versions.production.env`.

**Until infra.dx is merged into `main`, and a repo admin has added the runner and `DX_INFRA_TOKEN`**, steps 2 and 3 are manual:

1. In `versions.<env>.env`, set the service's `_TAG` to the image's commit SHA. Commit and push it to the branch the server has checked out (`feat/infra-repo` until the merge).
2. On the server, as `deploy`:

    ```bash
    cd /opt/dx/infra.dx && git pull && make start ENV=<env> ENV_DIR=/opt/dx
    ```

GitHub only offers the `update-tag` workflow once it's on `main`. After the merge, **Update image tag** in the infra repo's Actions tab does the first step for you, but its deploy job waits for a runner.

## Set up a project server

Start from a fresh Ubuntu server. The full DX version, with every prompt explained, is in [README, "Servers"](../README.md#servers).

1. **Lock it down, as root.** Check that you logged in with a key before you turn passwords off.

    ```bash
    echo 'PasswordAuthentication no' > /etc/ssh/sshd_config.d/00-no-passwords.conf && systemctl reload ssh
    ```

    ```bash
    ufw allow 22/tcp && ufw allow 80/tcp && ufw allow 443/tcp && ufw --force enable
    ```

    ```bash
    fallocate -l 4G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile && echo '/swapfile none swap sw 0 0' >> /etc/fstab
    ```

2. **Clone the infra repo and run its setup script, as root.** It installs Docker and creates the env files. Answer no to nginx, the nightly jobs and the data: they come later.

    ```bash
    apt-get update && apt-get install -y git make
    ```

    ```bash
    mkdir -p /opt/dx && git clone https://github.com/zimmerman-team/dataxplorer.git /opt/dx/infra.dx
    ```

    ```bash
    cd /opt/dx/infra.dx && bash scripts/setup.sh
    ```

3. **Create the `deploy` user** and hand it `/opt/dx`. Work as `deploy` from here on (`sudo -iu deploy`).

    ```bash
    adduser --disabled-password --gecos '' deploy && usermod -aG docker deploy && chown -R deploy:deploy /opt/dx
    ```

4. **Log in to ghcr.io as `deploy`.** The images are private. Use a classic GitHub token with only the `read:packages` scope, and log in again before it expires.

    ```bash
    echo <token> | docker login ghcr.io -u <github user> --password-stdin
    ```

5. **Fill in each env file**, `/opt/dx/.env.<env>`. Use new secrets. Where environments share a server, give each its own ports and a memory limit that fits.
6. **Start each environment.**

    ```bash
    cd /opt/dx/infra.dx && make start ENV=<env> ENV_DIR=/opt/dx
    ```

7. **Set up nightly backups, as `deploy`.** They stay on the server, so copy them somewhere else too.

    ```bash
    bash scripts/setup/setup_db_snapshots.sh /opt/dx
    ```

8. **Set up nginx and HTTPS, as root, once DNS points at the server.** Certificates renew on their own.

    ```bash
    bash scripts/setup/install_nginx.sh
    ```

9. **Register a self-hosted GitHub runner** that runs as `deploy`, with the label in the versions file's `RUNNER=` line. This needs a repo admin.
10. **Add the server to monitoring** (next section).

## Monitoring

One server watches every project: https://monitoring.staging.nyuki.io. How that server itself was built is in the monitoring repo's README, "Set up the monitoring server".

Each project server runs one agent, Grafana Alloy, for all of its environments. It collects:

- every container's logs, through the Docker socket
- nginx's logs and the systemd journal (SSH logins, out-of-memory kills)
- CPU, memory, disk and network, for the host and each container

It pushes them over HTTPS with the server's own password. Nothing is opened on the project server.

### Add a server

1. **On the server, as root**, clone the monitoring repo:

    ```bash
    mkdir -p /opt/monitoring && git clone https://github.com/zimmerman-team/monitoring.git /opt/monitoring/monitoring && chown -R deploy:deploy /opt/monitoring
    ```

2. **On the server, as `deploy`**, create the agent's settings. It asks for the server's name (`dx-staging`) and project (`dx`), then prints one line.

    ```bash
    cd /opt/monitoring/monitoring && make agent-env ENV_DIR=/opt/monitoring
    ```

3. **On the monitoring server, as root**, run this and paste that line:

    ```bash
    cd /opt/monitoring/monitoring && make add-agent
    ```

4. **On the server, as `deploy`**, start the agent:

    ```bash
    make agent-up ENV_DIR=/opt/monitoring
    ```

The server shows up in Grafana's **Servers** dashboard within a minute. Slack gets an alert when a server stops reporting, a disk fills up, a container goes down or keeps restarting, or a process is killed for lack of memory.

To find logs, use Grafana's **Explore**. For example, `{compose_project="dx-staging", service="server"} |= "error"`.

## Set up another project the same way

1. **In each app repo**, copy the pattern from dx.server:
    - **`Dockerfile`**: it copies in no secrets, the app logs to stdout, and it has a health endpoint.
    - **`Makefile`**: at least `setup`, `dev` and `build`.
    - **`.env.example`**: every setting, with values that work locally.
    - **`.github/workflows/image.yaml`**: change `IMAGE`, `SERVICE`, the infra repo it calls (`-R`) and the token's name.
    - **`.github/workflows/security.yaml`** and the Makefile's `audit` target: change the branch under `push`. Write the repo's `.trivyignore.yaml` with `scripts/trivy-baseline.sh <app repo>` ([APP-REPOS.md](APP-REPOS.md#security-check)).
    - **The token**: a repo admin adds `<PROJECT>_INFRA_TOKEN` as a secret. It's a fine-grained token with access to the infra repo only, and **Actions: Read and write**.
2. **Create the infra repo** by copying infra.dx, then change:

    | In | Change |
    |---|---|
    | `compose.yaml`, `compose.prod.yaml`, `compose.dev.yaml` | The services, images (`ghcr.io/zimmerman-team/<project>-<service>`), ports, volumes and health checks |
    | `Makefile` | The project prefix (`dx-$(ENV)`) and the folder list in `check-clones` |
    | `.env.example`, `versions.*.env`, `repos.txt` | The project's settings, services and repos |
    | `update-tag.yaml`, `switch-branch.yaml` | The `service` options |
    | `deploy.yaml`, `scripts/` | `/opt/dx` and `DX_ENV_DIR`. Drop the DX-only scripts (Kaggle, HDX, sample data) |
    | `scripts/setup/nginx_host_machine/` | The sites the project needs |

    `make check-compose` must pass, and the `Check` workflow runs it on every PR.
3. **Set up its servers** with the checklist in [Set up a project server](#set-up-a-project-server), using `/opt/<project>` instead of `/opt/dx`.
4. **Add each server to monitoring** (see [Add a server](#add-a-server)), with its own project name. If an app writes log files instead of logging to stdout (AIDA does), switch it to stdout, or add a file source to the monitoring repo's `agents/config.alloy`.

## Where things are

| | |
|---|---|
| DX infra repo | [zimmerman-team/dataxplorer](https://github.com/zimmerman-team/dataxplorer), checked out as `infra.dx` |
| Monitoring repo | [zimmerman-team/monitoring](https://github.com/zimmerman-team/monitoring) |
| DX test and staging | Server `dx-staging` (Hetzner, Ubuntu 26.04). Env files in `/opt/dx` |
| Monitoring | https://monitoring.staging.nyuki.io, on server `2.29.218.254`. Env file in `/opt/monitoring` |
| Images | `ghcr.io/zimmerman-team/dx-*`, private |

## Still to do (November 2026)

- **Merge the new setup into `main`.** It's on `feat/infra-repo` in infra.dx and `chore/standardisation` in monitoring, so a plain `git clone` gets the old setup until then.
- **Register the runner on dx-staging** and **add `DX_INFRA_TOKEN`** to each app repo. Both need a repo admin, and deploys stay manual until they're done.
- **Rebuild production.**
- **Copy backups off the server.**
- **Add an outside uptime check** on `https://monitoring.staging.nyuki.io/api/health`. Right now nothing alerts if the monitoring server itself goes down.
- **Add the CMS's nginx site** to `install_nginx.sh`.

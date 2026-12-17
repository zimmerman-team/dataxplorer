# The app repos

The infra repo only pins images; each app repo builds its own. This page lists what every app repo has, and what's still to do.

**Status:** the changes below are on a `chore/standardisation` branch in each app repo, cut from the branch staging follows (develop for client and server, main for the rest), each with an open pull request into that branch: [client #414](https://github.com/zimmerman-team/dataxplorer.client/pull/414), [server #102](https://github.com/zimmerman-team/dataxplorer.server/pull/102), [backend #29](https://github.com/zimmerman-team/dx.backend/pull/29), [AI API #1](https://github.com/zimmerman-team/general-ai-api/pull/1) and [CMS #2](https://github.com/zimmerman-team/cms.dataxplorer/pull/2). rawgraphs-charts is unchanged.

## What every app repo has

| File | What it's for |
|---|---|
| `Makefile` | The standard commands: `make setup` (dependencies and `.env`), `make dev` (run it on this machine), `make build` (the Docker image, as CI builds it), `make audit` (the security check's scan), plus `logs`, `migrate`, `charts`, `lint` where they apply |
| `.env.example` | Every setting, with values that work on this machine when the repos sit side by side (infra.dx's README shows the layout). In Docker, infra.dx sets them instead |
| `.nvmrc` or `.python-version` | The Node or Python version (client, server and CMS: Node 22.23, backend: Python 3.11; the AI API ignores `.python-version`, so its Makefile pins 3.11) |
| `Dockerfile`, `.dockerignore` | The production image. No secrets go into it: `.env`, key files and local data are ignored |
| `.github/workflows/image.yaml` | On every push: build the image, tag it with the commit SHA, push it to `ghcr.io/zimmerman-team/dx-<service>`, and tell infra.dx (`update-tag`), which deploys it wherever that branch is followed |
| `.github/workflows/security.yaml` | On every pull request, on pushes to the active branch, and every Monday: fail on a known high or critical vulnerability in the lock files that has a fix, unless `.trivyignore.yaml` lists it ([Security check](#security-check)) |
| `.trivyignore.yaml` | The known vulnerabilities the security check lets through, each with a reason and an expiry date |

| Repo | Image | `service` input | Active branch (test and staging follow `chore/standardisation` until production moves) |
|---|---|---|---|
| dataxplorer.client (`dx.client/`) | `dx-client` | `client` | `develop` |
| dataxplorer.server (`dx.server/`) | `dx-server` | `server` | `develop` |
| dx.backend | `dx-backend` | `backend` | `main` |
| general-ai-api | `dx-ai-api` | `ai-api` | `main` |
| cms.dataxplorer (`CMS-DX/`) | `dx-cms` | `cms` | `main` |

Tokens:

- **Pulling the images.** The packages are private. Each server logs in once with a classic token that has only `read:packages` (README, "Servers"); nothing in GitHub needs it.
- **`DX_INFRA_TOKEN`**, so a pushed image updates the environments that follow its branch. It's a repository secret in each app repo, which only a repo admin can add. It holds a fine-grained token with access to zimmerman-team/dataxplorer only and **Actions: Read and write** (the organisation may have to approve it). Until it's set, the image is still built and pushed (with a warning), and the tag is updated by hand: edit `versions.<env>.env`, or, once infra.dx is on `main`, run **Update image tag** in dataxplorer's Actions tab (service, branch, commit SHA), which write access is enough for.

Production runs exactly the image staging tested when its PR copies staging's tag.

## Security check

`security.yaml` runs [Trivy](https://trivy.dev) over the repo's lock files (`yarn.lock`, `requirements.txt`). It fails on a high or critical vulnerability that has a fixed version, unless `.trivyignore.yaml` lists that advisory for that exact package version and the entry hasn't expired. `make audit` runs the same scan on your machine, with `trivy` if it's installed and Trivy's Docker image otherwise.

- **What it sees.** Only what the lock files list. In the Node repos, Trivy leaves out `devDependencies`. In the Python repos it reads only `==` pins in `requirements.txt`, so that file lists every package, dependencies included: dx.backend's `make lock` writes it that way, and the AI API's is a full list too. It doesn't scan the Docker images, so not their OS packages or the rawgraphs-charts the client and server build in. dx.server's scan skips `rawgraphs-charts/`, which `make charts` builds there.
- **When it fails.** On a pull request that adds a vulnerable package or version. On a new advisory or a new fix for a package that's already in the lock file: that fails every pull request until it's dealt with, and the Monday run shows it first. And when an entry passes its `expired_at`.
- **What to do.** Upgrade the package. If it can't be upgraded yet, add an entry for that advisory and package version, with a statement that says why and an expiry date at most three months out. Delete entries once their upgrade has landed.
- **The lists** were written on 2026-12-16 and expire on 2027-03-16. They came from `scripts/trivy-baseline.sh <app repo> > <app repo>/.trivyignore.yaml` (with the repo's extra `make audit` flags, if any), which is also how a new repo starts. Trivy also checks a Node project itself as a package: the CMS's `package.json` is named `strapi` 0.1.0, after the Strapi starter, so it gets the old `strapi` npm package's advisories. Those 5 entries say so and have no expiry date.
- **Pinned versions.** trivy-action v0.36.0 by commit SHA, never a tag: in March 2026 its tags were pointed at code that stole CI secrets. Trivy 0.77.0 in the workflow, and the same version's image by digest in each Makefile. Update them together.
- **The Monday run** only runs from the default branch, which is `main` in all five repos, so in the client and server it starts once `develop` reaches `main`. GitHub sends scheduled-run failures to whoever last changed the `cron` line.

| Repo | Listed on 2026-12-16 (advisories) |
|---|---|
| dataxplorer.client | 120: 9 critical, 111 high |
| dataxplorer.server | 62: 5 critical, 57 high |
| dx.backend | 12 high |
| general-ai-api | 57: 7 critical, 50 high |
| cms.dataxplorer | 96: 6 critical, 90 high, plus 5 undated ones for the CMS itself |

Still to do, by a repo admin:
- Make the `Trivy` check required on each repo's active branch.
- Turn on Dependabot alerts in dataxplorer.client.

## Per repo

### dataxplorer.client (dx.client)

Done:
- Its own `Dockerfile`: builds rawgraphs-charts from a pinned commit (`RAWGRAPHS_REF`, the same one the server pins), links it in, builds the app, and serves `build/` with nginx on port 80, falling back to `index.html` for client-side routes.
- Settings when the container starts, not at build time: for Docker builds a small Vite plugin (`vite.config.ts`) turns every `import.meta.env.VITE_*` into a read from `window.__DX_ENV__`, and `docker/40-env-js.sh` writes the container's `VITE_*` variables to `env.js` when it starts. No app code changed; `yarn dev` still reads `.env`.
- nginx runs as the image's `nginx` user (uid 101), still on port 80: Docker lets a container's non-root processes use it. It owns only its temp files and `env.js`; the client has no volumes or key files. No dependency's install scripts run when it builds (`--ignore-scripts`).

Still to do:
- The Tests workflow (Cypress) runs the app against the API in the repo secret `REACT_APP_API`, and its calls fail with "Network Error" (the API is down, or doesn't accept the test's origin), so uploads, datasets, charts and stories time out. The login test passes. The secret needs to point at an environment that is up, which takes a repo admin. `develop` has failed this workflow since March 2026.

### dataxplorer.server (dx.server)

Done (on top of develop's Node 22 migration):
- `Dockerfile` on Node 22, without pm2: it runs `node .`. The server already migrates its schema when it boots; `make migrate` does it on its own.
- The chart renderer runs inside the server (`src/utils/renderChart.ts`) and imports `rawgraphs-charts/lib` from the repo root. The image builds rawgraphs-charts there from a pinned commit (`RAWGRAPHS_REF`, the same one the client pins), with only the runtime dependencies. Locally, `make setup` and `make charts` build the same commit, or your checkout with `RAWGRAPHS_DIR=../rawgraphs-charts`.
- No secrets in the image: the Dockerfile copies only `tsconfig.json`, `src/` and `public/`. Compose mounts `$SECRETS_DIR/server` at `/app/secrets`; set `GOOGLE_CALENDAR_KEY_FILE=/app/secrets/<file>`.
- It runs as the image's `node` user (uid 1000), and no dependency's install scripts run when it builds. Compose's `app-volumes` step hands the volumes it and the backend write to uid 1000 before either starts, since volumes made under the old images belong to root. Key files in `secrets/server` must be readable by others (644).
- `Dockerfile.dev` and the `initialise-server` / `rebuild-ssr` scripts, which built the old renderer, are gone; infra.dx's development setup uses the main Dockerfile.
- Logs go to stdout as well as `logging/dx_server.log` (a winston `Console` transport on both loggers in `src/config/logger/winston-logger.ts`); browser logs posted to `/logging` are marked `[client]`.
- The backend and AI API addresses come from `DX_BACKEND_URL` and `AIAPI_URL` (`src/config/services.ts`), which compose and `.env.example` set. The controllers used to build them from `ENV_TYPE`, calling the old setup's container names (`dx-backend-dev`, `dx-backend-staging`), which broke uploads and every other backend call outside production. Without the variables, the old rule still applies, so servers on the old setup keep working. Errors from an unreachable backend now return its message instead of crashing on `e.response.data`.

Still to do:
- Without pm2's cluster mode it's one Node process per container. If that's not enough, run replicas behind the host's nginx.
- `/ping` should return 200 only when the database is reachable.
- Story rendering (`renderStory` in `stories.controller.ts`) posts to `http://<host>:4400/render/story/<id>`, a service nothing provides any more (dx.backend has no such route), so it fails wherever it's called.

### dx.backend

Done:
- The `Dockerfile` no longer copies `kaggle.json` and `.hdx_configuration.yaml` in; compose mounts them from `$SECRETS_DIR/backend` into `/home/app`, and sets `HOME=/home/app` so that images still running as root find them there too.
- It runs as the image's `app` user (uid 1000, like the server's `node` user, as they share the staging and parsed data volumes); the code stays root's. Key files in `secrets/backend` must be readable by others (644).
- It copies in only `app.py`, `services/` and `scripts/` (infra.dx runs `scripts/backup-baseline-datasets.py` in the container), not the whole folder.
- `requirements.txt` pins every package, dependencies included, with its hashes; `requirements.in` is the list to edit, and `make lock` rebuilds `requirements.txt` from it. The image installs prebuilt wheels only, except the few packages that publish only source code, which the Dockerfile lists. rb-core.backend comes from a source archive of its pinned commit, since pip can't check a git checkout against a hash.
- It's on `python:3.11-bookworm`. The old base, `python:3.11-bullseye` (Debian 11), is end-of-life: its security packages are gone, so the old Dockerfile no longer builds at all.
- Locally, `make setup` makes a `.venv` (with uv when available) and `make dev` runs Flask with reloading. The backend needs `MONGO_USERNAME` and friends set, even to nothing, which `.env.example` does.
- Logs go to stdout as well as `logging/backend.log`: `app.py` adds a stdout handler next to rb-core's file handler. `LOG_LEVEL` sets the stdout level (default INFO; unknown values such as winston's `verbose` fall back to INFO); the file still gets everything from DEBUG up.

Still to do:
- Pin rb-core.backend to a release tag instead of commit `bde8d59`.
- `/health-check` should check MongoDB.

### general-ai-api

Done:
- Makefile, `.env.example` pointing at `../dx.backend/parsed-data-files/`, image workflow. Its `docker-compose.yml` now sets the container path itself.
- Its `/health-check/` sits behind the API key, so compose's health check sends `AIAPI_API_KEY`.
- `requirements.txt` pins every package with `==`, dependencies included (tqdm was a range, and setuptools, which nodeenv needs, wasn't listed), so the security check sees all of them.

Note: dx.server calls it on port 5000, which macOS's AirPlay Receiver can hold.

### cms.dataxplorer (CMS-DX)

Done:
- Makefile (`make dev` runs Strapi on SQLite, nothing to install), `.env.example`, image workflow. Both Dockerfiles (Node 22.23, Strapi 5.51) use the libvips that sharp ships: Alpine 3.23's own is new enough that sharp tries to compile against it, and fails.

The old CMS (its own compose and Postgres, outside infra.dx) was retired with the old staging server in November 2026. On the new server it runs through the `cms` profile in one environment, and the other environment points `VITE_CMS_API` at it (README, "Several environments on one server").

Still to do:
- If its content was backed up, restore it: a `pg_dump` into `dx-<env>_cms_db_data`, and `public/uploads` into `dx-<env>_cms_uploads`. Otherwise it starts empty.
- Add an nginx site for it to `scripts/setup/install_nginx.sh`, which only sets up the app and server sites.

### rawgraphs-charts

Unchanged, and not a service: the client and server build it in. Both Dockerfiles pin the same commit on `feat/DX-137` (`RAWGRAPHS_REF`); to update the charts, change both. Locally, the client links `../rawgraphs-charts`, and the server's `make charts` builds the pinned commit (or `../rawgraphs-charts` with `RAWGRAPHS_DIR`). rawgraphs-charts' own `yarn build` also still copies itself into `../dx.client` and `../dx.server/rawgraphs-charts`, which is where the server reads it.

### Central monitoring (separate server, planned)

Monitoring moves to one server for all projects, so infra.dx runs none of it. When that server is built (likely from the monitoring repo, formerly Central-Logging), each DX server needs one agent, set up by the monitoring side rather than by infra.dx:

- **Grafana Alloy**, as one container per server, whatever environments run there. It reads all container logs through the Docker socket (labelled with the compose project and service, so `dx-test` and `dx-staging` stay apart), and nginx's logs from `/var/log/nginx`. The server and backend log to stdout, so their log files don't need reading. It pushes logs to the central Loki and metrics to the central Prometheus, over HTTPS with credentials per server.
- **Host and container metrics** from Alloy too (its built-in node and cAdvisor exporters), replacing node-exporter and cAdvisor.
- Only outgoing connections from the DX servers: nothing new is published on them.

Points from the old per-server stack to carry over or drop:
- Promtail is deprecated; Alloy replaces it.
- The backend log is `logging/backend.log`; the old config's `dx_backend.log` path is stale.
- `minio/minio` can no longer be pulled from Docker Hub or Quay, so the central Loki needs other storage (filesystem, or S3-compatible object storage).
- The old per-server monitoring stacks went with the old servers in November 2026, so there's no monitoring until the central one is up.

## Branches

The old servers, which deployed from the submodule setup by building each repo's `Dockerfile` from `main` and `develop`, were retired in November 2026. Nothing builds that way any more, so every repo's `chore/standardisation` branch can merge into its active branch, dx.server and dx.backend included.

The infra repo doesn't care what the branches are called, so moving every repo to standard names (`main` and `develop`, plus `staging` if wanted) later is a one-line change per environment in the versions files.

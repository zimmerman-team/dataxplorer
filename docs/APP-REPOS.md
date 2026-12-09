# The app repos

The infra repo only pins images; each app repo builds its own. This page lists what every app repo has, and what's still to do.

**Status:** the changes below are on a `chore/standardisation` branch in each app repo, cut from the branch staging follows (develop for client and server, main for the rest), each with an open pull request into that branch: [client #414](https://github.com/zimmerman-team/dataxplorer.client/pull/414), [server #102](https://github.com/zimmerman-team/dataxplorer.server/pull/102), [backend #29](https://github.com/zimmerman-team/dx.backend/pull/29), [AI API #1](https://github.com/zimmerman-team/general-ai-api/pull/1) and [CMS #2](https://github.com/zimmerman-team/cms.dataxplorer/pull/2). rawgraphs-charts is unchanged.

## What every app repo has

| File | What it's for |
|---|---|
| `Makefile` | The standard commands: `make setup` (dependencies and `.env`), `make dev` (run it on this machine), `make build` (the Docker image, as CI builds it), plus `logs`, `migrate`, `charts`, `lint` where they apply |
| `.env.example` | Every setting, with values that work on this machine when the repos sit side by side (infra.dx's README shows the layout). In Docker, infra.dx sets them instead |
| `.nvmrc` or `.python-version` | The Node or Python version (client, server and CMS: Node 22.23, backend: Python 3.11; the AI API ignores `.python-version`, so its Makefile pins 3.11) |
| `Dockerfile`, `.dockerignore` | The production image. No secrets go into it: `.env`, key files and local data are ignored |
| `.github/workflows/image.yaml` | On every push: build the image, tag it with the commit SHA, push it to `ghcr.io/zimmerman-team/dx-<service>`, and tell infra.dx (`update-tag`), which deploys it wherever that branch is followed |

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

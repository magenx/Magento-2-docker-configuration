## Docker Configuration for Magento 2  
> Deploy secure and flexible docker infrastructure for Magento 2 in a matter of seconds.


<img width="124" height="" src="https://user-images.githubusercontent.com/1591200/117845471-7abda280-b278-11eb-8c88-db3fa307ae40.jpeg"/> <img width="112" height="" src="https://github.com/user-attachments/assets/941d358e-785d-4d5c-9903-720255e10c52"/> <img width="112" height="" src="https://user-images.githubusercontent.com/1591200/139601566-f4a62101-1ead-462e-a360-6397437de5cb.png"/> <img width="112" height="" src="https://user-images.githubusercontent.com/1591200/130320410-91749ce8-5af1-4802-af25-ffb36e7ded98.png"/>

<br />

> [!NOTE]
> By default the latest package versions are configured, above those recommended by Magento 2.  
> All images are [Docker Hardened Images](https://hub.docker.com/hardened-images/catalog) (`dhi.io`), pinned by SHA256 digest in `.env`.  
> This is a template. You are responsible for your server: permissions, upgrades, patches and security monitoring.

<br />

# :world_map: How it works

```
                 HOST_PRIVATE_IP:HOST_PRIVATE_PORT  (TLS terminated in front: load balancer / proxy)
                                  │
                              [ varnish ]  full page cache
                                  │
                               [ nginx ]  nginx/templates, from magenx/Magento-nginx-config
                              │       │
                         [ php-fpm ]  [ imgproxy ]  image resize / webp / avif
                              │
   ┌──────────────┬───────────┼────────────┬──────────────┐
[ mariadb ]   [ cache ]   [ session ]  [ rabbitmq ]  [ opensearch ]
              valkey      valkey

 admin browser --> Cloudflare Access --tunnel--> [ cloudflared ] --> nginx:8081  Magento admin, /rabbitmq/, /mariadb/
                                                                     [ adminer ]  MariaDB web UI (profile adminer)

[ magento ]  one-off CLI container: bin/magento, composer, n98-magerun2
[ cron ]     supercronic runs bin/magento cron:run every minute
```

- **Networks:** `frontend` (web, cache, search, queue) and `backend` (database). MariaDB is only on `backend` and not published on the host.
- **Code layout:** releases with a `current` symlink, same pattern as zero-downtime deploys:
  ```
  /opt/BRAND/
  ├── stack/                        stack releases of magenx-deputy-go
  │   ├── releases/vX.Y.Z/          signed stack bundle: compose files, .env, lock file
  │   ├── current -> releases/vX.Y.Z
  │   └── shared/                   .env.customer, custom/, .env.secrets (deputy-stack.yaml)
  └── magento/
      ├── releases/<tag>/           magento code (one folder per release)
      ├── public/current -> ../releases/<tag>
      └── shared/                   persistent data, survives releases
          ├── var/
          └── pub/media/
  ```
- **Read-only code:** `php`, `nginx` and `cron` mount `releases` and `public` read-only. Only the `magento` CLI container can write code. `shared/var` and `shared/pub/media` are writable.
- **User namespace remap:** docker daemon runs with `userns-remap: default`. Container UID `65532` (hardened image user) maps to host UID `165532`, so host files are owned by `165532`.
- **Logs:** every container logs to host syslog, tagged `[ container_name ]`.

More details: [SECURITY-AND-FOLDERS.md](SECURITY-AND-FOLDERS.md)

<br />

# :rocket: Deploy your project

### Requirements
- Fresh Linux host: Debian 12/13 or Ubuntu 22/24, root access.
- The stack bundle and images of a release of this repository (or the provider's platform fork) in an OCI registry (ghcr.io, Docker Hub, ...), see [Build, test and release images](#package-build-test-and-release-images) and [Automatic deploys with magenx-deputy-go](#automatic-deploys-with-magenx-deputy-go).
- The shop's Magento releases in an OCI registry (`deploy.oci_repository` of magenx-deputy-go, built by the shop repository's own pipeline), with the stack's `php/config/cli/env.php` committed as `app/etc/env.php.dist`: the shop's build never runs `bin/magento` with the stack's services, and deputy links `app/etc/env.php` to it on every server.
- Read-only registry tokens: one of the platform (stack bundle and images, `--registry-user` and `REGISTRY_PASSWORD`) and, when the shop's code is on another registry or has its own token, one of the code (`--code-registry-user` and `CODE_REGISTRY_PASSWORD`; default: the platform one). ghcr.io: a classic PAT with `read:packages` (it reads every package the user can read). Docker Hub: repositories `docker.io/<namespace>/<repository>`, an organization access token limited to the repositories the server pulls, or a read-only personal access token. magenx-deputy-go with the stack registry login for the bundle (see [Automatic deploys](#automatic-deploys-with-magenx-deputy-go)) for a separate code login or Docker Hub.
- Domain name, and a load balancer / proxy in front for TLS.

The server never builds an image, clones a repository or logs in to `dhi.io`: [magenx-deputy-go](https://github.com/magenxcommerce/magenx-deputy-go) deploys the signed stack bundle and the Magento releases from the registry and keeps following their tags.

<br />

### Step 1. Bootstrap host with `docker.sh`
> `BRAND` is the platform name of the stack's master `.env` (`BRAND`), e.g. `magento`. It names `/opt/BRAND`, the compose project, the database, users, queue vhost and search index prefix.
```
curl -fLo docker.sh https://raw.githubusercontent.com/magenx/Magento-2-docker-configuration/main/docker.sh
REGISTRY_PASSWORD=<token> TUNNEL_TOKEN=<token> bash docker.sh BRAND --domain shop.example.com \
  --stack-repository ghcr.io/<provider>/magento-stack --code-repository ghcr.io/<owner>/<shop>-release \
  --registry-user <registry user> --leader --install
```
The shop's code on another registry or with its own token, e.g. Docker Hub:
```
REGISTRY_PASSWORD=<platform token> CODE_REGISTRY_PASSWORD=<shop token> bash docker.sh BRAND --domain shop.example.com \
  --stack-repository ghcr.io/<provider>/magento-stack --code-repository docker.io/<namespace>/<shop>-release \
  --registry-user <platform user> --code-registry-user <shop user> --leader --install
```
Options:
- `--install`: new shop, the first code deploy runs `setup:install` on the empty database. Leave it out to move an existing shop here (Step 2).
- `--leader`: this server runs the database step and `cache:flush` of code deploys, one server per environment.
- `--env ENV`: a server of another environment, e.g. `--env staging` (see [Environments](#environments)): follows code tag `ENV` and loads the committed `.env.ENV`.
- `--stack-tag TAG`: the stack tag to follow (default `production`), e.g. `canary`.
- `--customer DIR`: copy `.env.customer` and `custom/` of a checkout of the customer's repository to the server.
- `--cosign-key FILE` or `--source URL`: the release workflow's public key, by default `cosign/cosign.pub` of this repository; `--source` is the raw base URL of a fork.
- `--listen ADDR`: deputy `POST /check` and `GET /status` (default `127.0.0.1:8082`).
- `--profiles LIST`: compose profiles deputy starts, e.g. `backup` (see [Backups](#floppy_disk-backups)) or `adminer,backup`; `none` for none. A run without it keeps the profiles of the current deputy config.
- `--non-interactive`: for cloud-init and other unattended installs (accepts the terms, keeps old config files on apt upgrade).
- `TUNNEL_TOKEN`: the Cloudflare Tunnel token, see [Private admin access](#lock-private-admin-access-cloudflare). Without one cloudflared is not deployed.

What the script does, in order:
1. Asks you to agree to the terms (not with `--non-interactive`).
2. Writes `/etc/docker/daemon.json` with `"userns-remap": "default"` when it has none, and stops if an existing file lacks it.
3. Adds the official Docker apt repo, upgrades the system and installs `docker-ce`, `buildx`, `compose` plugin, plus `syslog-ng-core acl curl vim screen`. Raises kernel key limits (`/etc/sysctl.d/99-docker-maxkeys.conf`).
4. Installs cosign, cachetool and magenx-deputy-go with `scripts/install_tools.sh` (pinned versions, sha256 checked) and the cosign public key as `/etc/magenx-deputy-go/cosign.pub`.
5. Seeds the server files in `/opt/BRAND/stack/shared`: `--customer` files, `DOMAIN` in `.env.customer`, `TUNNEL_TOKEN` in `.env.secrets`. Existing files are kept.
6. Until the first Magento release, `/opt/BRAND/magento/public/current` points at an empty placeholder release, so php-fpm and cron start.
7. Writes `/etc/magenx-deputy-go/config.yaml`, `/etc/magenx-deputy-go/env` (`REGISTRY_PASSWORD`, `CODE_REGISTRY_PASSWORD`, `IS_LEADER`, mode 600) and the `magenx-deputy-go` systemd unit. Installs `/usr/local/sbin/doco`, a command for `magenx-deputy-go compose --` (docker compose of the deployed stack, from any folder, also in scripts and cron). Removes the `~/.bashrc` alias and exports of earlier versions.
8. `magenx-deputy-go bootstrap -skip-code` deploys the stack tag to `/opt/BRAND/stack/releases/vX.Y.Z` and links it as `/opt/BRAND/stack/current`. The bundle's `deputy-stack.yaml` creates what is missing:
   - `.env.customer` and `custom/` from their templates, `custom/` with an ACL for the container user (host UID `165532`, userns-remap);
   - `.env.secrets` with random passwords for MariaDB, Valkey and RabbitMQ, the admin path, profiler key, varnish secret, `CRYPT_KEY` and `GRAPHQL_ID_SALT`. A key that is missing or empty is generated, an existing value is never changed;
   - the `/opt/BRAND/magento` folders (`releases`, `public`, `shared/var`, `shared/pub/media`) with owner `165532`, modes and ACLs.

   Then deputy checks the bundle and image signatures, pulls and starts the stack (`up --wait`).
9. With `--install`, or once the server has a Magento release, starts the deputy service: it deploys the Magento release of code tag `ENV` (Step 3). Otherwise it only enables it.

`docker.sh` is safe to run again, e.g. to add `--install` or a `TUNNEL_TOKEN`: it keeps `daemon.json`, the secrets and customer files, and rewrites the deputy config.

> [!WARNING]
> `.env.secrets` (`/opt/BRAND/stack/shared/.env.secrets`) is the only copy of the server's passwords and `CRYPT_KEY`. Back it up off the server: without `CRYPT_KEY` Magento cannot decrypt its stored config values. Never commit it unencrypted.

<br />

### Step 2. Customer settings, or an existing shop
Server files are in `/opt/BRAND/stack/shared`, linked into every stack release. Deputy creates them once and never overwrites them:

| File | What to set |
|---|---|
| `.env.customer` | `DOMAIN` (set by `--domain`), `TIMEZONE`, `HOST_PRIVATE_IP` / `HOST_PRIVATE_PORT` (where varnish listens, your load balancer target), memory sizes (`VALKEY_*_SIZE`, `VARNISH_SIZE`, `OPENSEARCH_XMS/XMX`) |
| `custom/php.ini`, `custom/varnish.vcl` | php settings and optional extensions, VCL included by `default.vcl`, see [Platform images](#platform-images) |
| `.env.secrets` | `COMPOSER_AUTH` (`repo.magento.com` keys, only for composer on the server), `TUNNEL_TOKEN`; generated passwords and keys |

After a change, apply it from the deployed stack:
```
cd /opt/BRAND/stack/current
doco up -d --no-build        # .env.customer, .env.secrets
doco restart php cron varnish # custom/
```
`.env.customer` cannot set a value built into the images: `scripts/check_env_overrides.sh` stops the stack deploy.

**Existing shop** (without `--install`): import before the first code deploy, then start deputy.
1. Set the shop's `CRYPT_KEY` in `.env.secrets` (and `GRAPHQL_ID_SALT` if it has one), then `doco up -d --no-build`.
2. Import the database dump (see [Daily operations](#gear-daily-operations)) and copy `pub/media` to `/opt/BRAND/magento/shared/pub/media` (owner `165532`).
3. `systemctl start magenx-deputy-go`.

<br />

### Step 3. Magento releases
Deputy deploys the Magento release of code tag `ENV` (the shop pipeline moves it) to `/opt/BRAND/magento/releases/<tag>`, links `var` and `pub/media` to `shared/` and `app/etc/env.php` to the release's `app/etc/env.php.dist`, and runs `scripts/magento_db.sh` of the deployed stack on the leader before it switches `public/current`:
- the database has tables: `setup:upgrade --keep-generated` when `setup:db:status` reports changes;
- the database is empty and the server was set up with `--install`: `setup:install` with the connections of `.env.secrets`, no admin user. It writes a copy of `app/etc/env.php` of its own; the link to the release's `app/etc/env.php.dist` (the stack's `php/config/cli/env.php`, which reads the connections and keys from the container environment) comes back afterwards;
- the database is empty otherwise: the deploy stops, import the database first (Step 2).

Then `cache:flush`. Status and logs:
```
curl -s http://127.0.0.1:8082/status
journalctl -u magenx-deputy-go -f
```
Check the server, any time: `bash /opt/BRAND/stack/current/scripts/deploy_check.sh` (deputy, the stack and its containers, the Magento release, `setup:db:status`, `app:config:status`, the shop over HTTPS and GraphQL). It asks before it starts a deputy check, waits for the first code deploy and can create the admin user; `-y` runs it without questions.

New shop: create the admin user, then move the admin to the private hostname, see [Magento admin URL](#magento-admin-url). Until then the admin is on `https://DOMAIN/ADMIN_PATH` (`ADMIN_PATH` is in `.env.secrets`) for everyone, nginx does not filter the admin path.
```
cd /opt/BRAND/stack/current
doco run --rm magento admin:user:create --admin-user=admin --admin-email=admin@DOMAIN --admin-firstname=Admin --admin-lastname=Admin
```

What runs, built by the release workflow:
- **php** image with 3 targets: `php` (php-fpm), `magento` (CLI + composer + n98-magerun2), `cron` (supercronic). PHP extensions compiled from source, `lz4`, `igbinary`, `phpredis` via PIE.
- **nginx** with the `zstd` module and its configs from `nginx/templates`, nothing rendered at build: per-customer values are rendered by compose at start. Every server block in `sites-available` is enabled: the shop on `nginx:80` behind varnish, and the private admin vhost on `nginx:8081` for cloudflared.
- **cloudflared** is the Cloudflare Tunnel client on its hardened image, see [Private admin access](#lock-private-admin-access-cloudflare).
- **adminer** (profile `adminer`) is the `adminer` target of the php image: php-fpm with the MySQL-only Adminer file.
- **varnish** with `vmod_dynamic`.
- **opensearch** with `analysis-icu` and `analysis-phonetic` plugins, without the security plugin: no TLS certificates, users or passwords. It holds the Magento catalog index only (rebuilt by `indexer:reindex`) and is on the `backend` network, reachable by php, magento, cron and adminer only, which hold the MariaDB password anyway. On a server installed with an OpenSearch login, turn it off in Magento after the update:
  ```
  doco run --rm magento config:set catalog/search/opensearch_enable_auth 0
  doco run --rm magento cache:flush
  ```
- **valkey** with 2 targets: `cache` (volatile, `allkeys-lru`) and `session` (RDB + AOF persistence, `noeviction`: a full session store fails new writes instead of logging shoppers out, so size `VALKEY_SESSION_SIZE` with headroom).
- **mariadb** with every commit on disk before the shop sees it (`innodb_flush_log_at_trx_commit=1`, `sync_binlog=1`) and the binary log on (`mariadb-bin.*` in the `mariadb` volume, ROW format, compressed): a backup of a full copy plus the binary log restores up to the second before a crash or a bad statement. The server keeps 2 days of binary log, at most 5G (`max_binlog_total_size`); [Backups](#floppy_disk-backups) ship it off the server. `stop_grace_period: 60s` gives InnoDB a clean shutdown on `docker stop`. MariaDB 12.3 LTS, the version Magento 2.4.9 is tested with; `innodb_snapshot_isolation=OFF` keeps the behaviour of 11.4, see `mariadb/config/my.cnf`.
  - **Upgrade a server from 11.4:** take a dump first (`doco exec backup backup.sh once`, or `mariadb-dump`), then deploy. The first start on 12.3 upgrades the system tables (`MARIADB_AUTO_UPGRADE="yes"` in `.env`): `doco logs mariadb` shows the upgrade, and `doco exec mariadb mariadb --version` shows 12.3. The binary log numbering continues, so the backups keep their lineage. Upgrade MariaDB before Magento 2.4.9, as Adobe advises; going back to 11.4 needs a restore from the dump.

<br />

# :lock: Private admin access (Cloudflare)
Magento admin, RabbitMQ management (`/rabbitmq/`) and Adminer (`/mariadb/`) on one private hostname, with no public admin path and no address allowlist to keep up to date. cloudflared starts with the stack: the shop's DNS is on Cloudflare, so it is one more step there and admins need only a browser. Who may open which tool is decided by Cloudflare Access applications, listed in the App Launcher. The Zero Trust free plan covers 50 users.

cloudflared sends everything to one admin-only nginx vhost, `nginx:8081` (`nginx/templates/sites-available/private_admin.conf`), never published on the host. Varnish is not in this path, so admin pages are never cached:
```
 https://<private hostname>/ADMIN_PATH/  -> Magento admin (/ answers 404, other paths go to Magento)
 https://<private hostname>/rabbitmq/    -> rabbitmq:15672   (management path_prefix, RABBITMQ_SERVER_ADDITIONAL_ERL_ARGS)
 https://<private hostname>/mariadb/     -> adminer:9000     (php-fpm, adminer profile)
```
The tools keep their own logins: RabbitMQ user `BRAND` with `RABBITMQ_PASSWORD`, Adminer the MariaDB user (`MARIADB_USER` / `MARIADB_PASSWORD` from `.env.secrets`, server `mariadb`). Adminer runs only with the `adminer` profile: the MySQL-only release of [Adminer](https://www.adminer.org) (`ADMINER_VERSION`, checked against `ADMINER_SHA256` at build time) on the stack's own php-fpm image with `pdo_mysql`, target `adminer` of `php/Dockerfile`. No PostgreSQL, SQLite or other drivers, no environment in the workers, sessions on a tmpfs. Started while nginx is already running, `/mariadb/` answers 502 for up to 30 seconds, until nginx resolves the new container (`resolver ... valid=30s`).

### Cloudflare (starts with the stack)
```
 admin browser --HTTPS--> Cloudflare edge (Access login, App Launcher) --tunnel--> cloudflared container (outbound only)
   https://<private hostname>  -> http://nginx:8081   Magento admin, /rabbitmq/, /mariadb/
```
- Image: built from `cloudflared/Dockerfile` on the `CLOUDFLARED_IMAGE` base, released with the other stack images.
- Settings: the `TUNNEL_*` variables in `.env`, `TUNNEL_TOKEN` in `.env.secrets`. The tunnel is managed in the dashboard: one hostname to `http://nginx:8081` (the paths behind it are in this repository). The container joins `frontend`.
- The hostname is in public DNS and shows up in certificate logs. Without a login accepted by Access, requests stop at Cloudflare and never reach the server: nothing on the server listens for this hostname publicly, so Access cannot be bypassed. Pick a neutral name, not `admin.`.

Setup, once:
1. [Cloudflare Zero Trust](https://one.dash.cloudflare.com): create the organization (team name) on the free plan. Login methods, under **Integrations > Identity providers > Add new identity provider**: **One-time PIN** (a code by email; new organizations do not get it automatically), or Google, Microsoft or GitHub with MFA enforced there. Admins need no Cloudflare account. Optionally create an Access group (Access controls > Access groups, e.g. `magento-admins`) and use it in every policy below, so adding or removing a person is one edit.
2. Access controls > Applications > Add an application > Self-hosted, one application per tool, each with its own Allow policy (the group, or narrower emails) and shown in the App Launcher (`https://<team>.cloudflareaccess.com`):
   - `<private hostname>` (whole hostname, **empty path**): Magento admin. It also covers `/`, the admin's `/static/` and `/media/` and anything not listed below. With a path here (e.g. the admin path), every other path reaches nginx without a login. App Launcher URL: `https://<private hostname>/<ADMIN_PATH>/`. Session duration: a working day or less.
   - `<private hostname>/rabbitmq`, `<private hostname>/mariadb`: the tools, for fewer people if wanted. The more specific path wins.

   In each application, select the login methods to offer; with only one, turn on **Apply instant authentication**. A one-time PIN is only sent to an email its policy includes.
3. Networks > Tunnels > Create a tunnel > Cloudflared. Copy the token from the docker command into `.env.secrets`:
```
TUNNEL_TOKEN="eyJ..."
```
4. Tunnel > Published application routes (older dashboards: Public hostnames): add the private hostname, service type HTTP, URL `nginx:8081`. Add it only after the Access applications from step 2 exist. Not Networks > Routes: hostname and CIDR routes there are private network routes that only devices with the Cloudflare One client can use. Check from a machine without a login: every path must redirect to the Access login, never to a path on the hostname:
```
curl -sI https://<private hostname>/ | grep -i '^location'
curl -sI https://<private hostname>/anything | grep -i '^location'
```
5. Add `adminer` to `COMPOSE_PROFILES` in `.env` for the MariaDB UI. Build and start the containers (with the release workflow the images come from the release instead). The tunnel shows Healthy in the dashboard, the containers turn `healthy`:
```
doco up -d --build nginx rabbitmq cloudflared adminer
```
6. Magento admin URL `https://<private hostname>/`, see [Magento admin URL](#magento-admin-url).

Admins:
- Sign in once at the App Launcher (`https://<team>.cloudflareaccess.com`), which lists the applications each admin's policies allow, or open a tool's URL directly.
- Add or remove: edit the Access group (or the emails in the policies), or the group in the login provider. Ongoing sessions: My Team > Users > Revoke.
- Magento admin: `https://<private hostname>/<ADMIN_PATH>/` (`/` answers 404). RabbitMQ: `https://<private hostname>/rabbitmq/`, Adminer: `/mariadb/`. MariaDB is not published on the host: use Adminer, or the client in its container: `. .env.secrets && doco exec -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb mariadb -uroot`.
- If admin pages fail on blocked XHR requests, check Security > Events for challenges on the private hostname and add a WAF skip rule for it.

> [!WARNING]
> Anyone who can edit the tunnel in the Zero Trust dashboard can publish any service on the `frontend` network, Valkey and RabbitMQ included (OpenSearch and MariaDB are on `backend`, out of its reach). Give dashboard roles to as few people as possible, and never add a public hostname without an Access application in front of it.

### Magento admin URL
Point the Magento admin to the private hostname (the trailing slash is required). After this the admin answers there only:
```
doco run --rm magento config:set admin/url/use_custom 1
doco run --rm magento config:set admin/url/custom https://<private hostname>/
doco run --rm magento cache:flush
```
- Magento also stores the custom URL as base URL of the admin store (`stores` / `0`), so admin static files and media load from the private hostname too, no CORS. Keep `web/secure/base_static_url` and `base_media_url` empty or on `{{secure_base_url}}`: an absolute URL to `DOMAIN` or a CDN breaks the admin (Knockout templates and fonts need CORS). Check:
```
. .env.secrets && doco exec -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb mariadb -uroot BRAND -e "SELECT scope, scope_id, path, value FROM core_config_data WHERE path LIKE 'web/%base%url' OR path LIKE 'admin/url/%'"
```
- nginx does not know `ADMIN_PATH`: it is in the php environment only (`app/etc/env.php`). Magento serves the admin on the custom URL's host only, the admin path on `DOMAIN` answers 404. Check: `curl -s -o /dev/null -w '%{http_code}' https://DOMAIN/<ADMIN_PATH>/`.
- Back to the admin on `DOMAIN`: `config:set admin/url/use_custom 0`, then run the check above. Delete the `stores` / `0` `web/secure/base_url` and `web/unsecure/base_url` rows if they still hold the private hostname, flush the cache. The admin is then public on `DOMAIN`, guarded only by the random `ADMIN_PATH` and the Magento login.

<br />

# :gear: Daily operations

- Magento CLI, composer, n98-magerun2 (one-off `magento` container, removed after run):
```
doco run --rm magento cache:flush
doco run --rm magento setup:upgrade
doco run --rm magento composer require vendor/module
doco run --rm magento n98 --version
```
- Commands inside running containers:
```
doco exec -it php php -v
doco exec -it php top
. .env.secrets
doco exec -it cache valkey-cli -h cache -p 6379 -a "$VALKEY_PASSWORD" info
doco exec -it session valkey-cli -h session -p 6379 -a "$VALKEY_PASSWORD" ping
doco exec -it nginx nginx -t
```
- `doco` is `magenx-deputy-go compose --`: docker compose of the deployed stack (`/opt/BRAND/stack/current`) with its lock file and env files, from any folder. Run the commands below that read `.env.secrets` from `/opt/BRAND/stack/current`.
- Credentials: all passwords are in `/opt/BRAND/stack/shared/.env.secrets` (`MARIADB_ROOT_PASSWORD`, `MARIADB_PASSWORD`, `VALKEY_PASSWORD`, `RABBITMQ_PASSWORD`). OpenSearch has no login.
- Database shell:
```
. .env.secrets && doco exec -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb mariadb -uroot
```
- Import a SQL dump into the `BRAND` database. `-T` turns off the TTY, otherwise compose stops with `cannot attach stdin to a TTY-enabled container`. The password goes in `MYSQL_PWD`: `-p` asks on a terminal, there is none. A dump usually drops and recreates its tables, so back up the current database first:
```
. .env.secrets && doco exec -T -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb mariadb -uroot BRAND < backup.sql
```
- PHP OPcache of the running php-fpm (`opcache_get_status` / `opcache_reset` over FastCGI with [cachetool](https://github.com/gordalina/cachetool), installed by `docker.sh`; on an existing server run `bash scripts/install_tools.sh cachetool` once), e.g. after a release symlink switch. As root, from `/opt/BRAND/stack/current`:
```
bash scripts/opcache.sh opcache:status
bash scripts/opcache.sh opcache:reset
```
- Recreate one service after a change of `.env.customer` or `.env.secrets`:
```
doco up -d --no-build nginx
```
- Stop and remove containers (named volumes and `/opt/BRAND/magento` are kept):
```
doco down
```

<br />

# :floppy_disk: Backups

The `backup` service (profile `backup`, `backup/backup.sh`) backs up the shop database with [restic](https://restic.net) to a repository off the server, e.g. an S3 bucket (Hetzner Object Storage, AWS S3, any S3-compatible storage):
- a full `mariadb-dump` every night at `BACKUP_DUMP_TIME` (`TIMEZONE`), streamed into restic, with the binary log position of the dump (`--master-data=2`);
- the binary log files of the `mariadb` volume (mounted read-only) every `BACKUP_BINLOG_INTERVAL` seconds (60): at most this much of the last orders is lost when the server is lost;
- `restic forget` after each dump (`BACKUP_KEEP_DAILY` 14, `_WEEKLY` 8, `_MONTHLY` 6), `prune` and `check` on Sundays. restic encrypts, deduplicates and compresses everything.

A restore imports the latest dump before a point in time and replays the binary log from the dump's position up to it: the database as it was at that second, e.g. just before a bad import or a deleted table.

Set it up on the leader only, one backup per database:
1. A bucket, with its own access keys for this server. Hetzner: Object Storage, a bucket in another location than the server.
2. `/opt/BRAND/stack/shared/.env.customer`: `BACKUP_REPOSITORY="s3:https://fsn1.your-objectstorage.com/<bucket>/<shop>-production"` (its own path per server and environment) and `BACKUP_S3_REGION="fsn1"` when the provider needs a region.
3. `/opt/BRAND/stack/shared/.env.secrets`: `BACKUP_PASSWORD` (the restic repository password, e.g. `openssl rand -base64 32`), `BACKUP_S3_ACCESS_KEY`, `BACKUP_S3_SECRET_KEY`.
4. `bash docker.sh BRAND ... --profiles backup` (the other options as before): deputy starts the `backup` service on the next stack deploy. The first run creates the repository and takes a dump.

> [!WARNING]
> Keep a copy of `BACKUP_PASSWORD` and of the repository URL outside the server, e.g. in a password manager. Without the password no backup can be read, and the server that holds it is the one a restore replaces.

> [!NOTE]
> The S3 keys of the server can delete backups: restic `prune` needs to. Turn on versioning or object lock of the bucket, with a lifecycle rule that removes old versions, so that someone with the keys cannot remove the backups for good.

Status, e.g. after a deploy (`scripts/deploy_check.sh` runs it too):
```
doco exec backup backup.sh status
doco run --rm backup snapshots
doco run --rm backup restic stats
```
`status` exits 1 when the last binary log snapshot is older than a few intervals, the last dump older than 26 hours, or a step failed. The service has no healthcheck: a failing backup, e.g. an S3 outage, must not stop or roll back a stack deploy. Watch `status` or the `backup` lines of the syslog instead.

Restore, on the same server or a new one set up with the same `BACKUP_REPOSITORY`, `BACKUP_PASSWORD` and S3 keys (`--profiles` without `backup` until the restore is done). The time is in `TIMEZONE`; without `--time` the restore goes to the end of the binary log, e.g. after the server was lost:
```
doco stop php cron backup
doco run --rm backup restore --time "2026-12-26 14:05:00"
doco start backup cron php
doco run --rm magento cache:flush
```
It shows the dump and binary log snapshot it uses and asks before it drops the database. `--dump-only` restores the dump alone. The restored database starts a new lineage: the backup service takes a new dump first, and the binary log of the old history stays in the repository under its own lineage tag.

Every backup belongs to a lineage, one continuous binary log of one database. A binary log that starts again at a lower number (a new database volume, `RESET MASTER`) starts a new lineage with a new dump, and a server without backup state refuses a repository that has backups already: restore them, or use a new `BACKUP_REPOSITORY` path.

### Test the backups
A backup counts once a restore from it has worked. Run the checks in this order: 1 on every server with backups, 2 on staging, 3 once a month and after every change of the backup settings.

1. **After turning it on.** From `/opt/BRAND/stack/current`:
   ```bash
   doco logs backup | tail                  # "lineage ...", "mariadb-dump BRAND", "dump done"
   doco exec backup backup.sh status        # exits 0: binary log a minute ago, dump today
   doco run --rm backup snapshots           # a dump group and a binary log group of this lineage
   ```
   Save a product in the admin or place a test order, wait `BACKUP_BINLOG_INTERVAL`, and run `status` again: the binary log snapshot is 0 or 1 minutes old. In the S3 console the bucket has the repository path with `config`, `data/`, `index/`, `snapshots/`.

2. **Restore to a point in time, on staging.** It replaces the staging database. A marker table shows that the restore stops at the given second:
   ```bash
   cd /opt/BRAND/stack/current && . .env.secrets
   db() { doco exec -T -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb mariadb -uroot -N BRAND -e "$1"; }
   db "CREATE TABLE backup_drill (id INT PRIMARY KEY); INSERT INTO backup_drill VALUES (1)"
   sleep 90
   point=$(doco run --rm --no-deps --entrypoint date backup '+%F %T')   # in TIMEZONE, as the restore reads it
   sleep 5
   db "INSERT INTO backup_drill VALUES (2)"
   sleep 90                                     # the binary log snapshot with row 2
   doco stop php cron backup
   doco run --rm backup restore --time "${point}"
   db "SELECT GROUP_CONCAT(id) FROM backup_drill"   # 1: row 2 came after the point
   doco run --rm backup restore                     # to the end of the binary log
   db "SELECT GROUP_CONCAT(id) FROM backup_drill"   # 1,2
   db "DROP TABLE backup_drill"
   doco start backup cron php
   doco run --rm magento cache:flush
   doco exec backup backup.sh status                # a new lineage: the backup service takes a dump first
   ```

3. **Restore the production backups on a throwaway server.** This shows that the backups, the password copy outside the server and the steps work without the production server, and how long a restore takes:
   - `docker.sh` as for a new server, **without** `--profiles backup` and without `--install`: a backup service there would write into the production repository;
   - `.env.customer` with the production `BACKUP_REPOSITORY` and `BACKUP_S3_REGION`, `.env.secrets` with the production `BACKUP_PASSWORD`, `BACKUP_S3_ACCESS_KEY`, `BACKUP_S3_SECRET_KEY`;
   - wait until mariadb is healthy (`doco ps mariadb`), then restore and compare with production:
   ```bash
   doco run --rm backup restore
   . .env.secrets && doco exec -T -e MYSQL_PWD="$MARIADB_ROOT_PASSWORD" mariadb mariadb -uroot BRAND \
     -e "SELECT COUNT(*), MAX(created_at) FROM sales_order"
   ```
   The newest order is at most `BACKUP_BINLOG_INTERVAL` older than the newest order of production. Note the time the restore took, then delete the server.

<br />

# :package: Build, test and release images
For a per-customer repository: images are built in GitHub Actions, pushed to the image registry (variable `IMAGE_REGISTRY`, default `ghcr.io/<owner>`) and the server only pulls them.  
`.github/workflows/release.yml` runs on every push to `main`:
1. [release-please](https://github.com/googleapis/release-please) keeps a release PR from [conventional commits](https://www.conventionalcommits.org/) (`fix:` patch, `feat:` minor, `feat!:` major). Merging it creates a **draft** release and tag `vX.Y.Z`.
2. `scripts/image_fingerprint.sh` hashes the inputs of each image: build args the Dockerfile declares (incl. base image digests), target, build context files and build secret. Images are tagged `<IMAGE_REGISTRY>/BRAND-<service>:<fingerprint>`. A tag that already exists is reused, only changed images are built, with `docker buildx bake` from `docker-compose.yml` and a registry layer cache (`:buildcache`).
3. Scans the changed images with [Trivy](https://trivy.dev) (`scripts/scan_images.sh`, vulnerabilities only). A CRITICAL or HIGH CVE that has a fixed version fails the build, CVEs without a fix are listed in the job summary.
4. Starts the stack with `docker-compose.ci.yml` (json-file logging, varnish and the private admin vhost on localhost), waits for all health checks, checks php extensions, composer, `nginx -t` and `cloudflared version`, then the private admin vhost: `/` answers 404, `/rabbitmq/` the RabbitMQ UI and `/mariadb/` the Adminer login page. Generates an SPDX SBOM of every image with [Syft](https://github.com/anchore/syft).
5. Pushes the new images and tags all 13 (`adminer` and `backup` included, whatever `COMPOSE_PROFILES` says) with the release version as well (`BRAND-<service>:X.Y.Z`, same digest as the fingerprint tag). Signs every image digest with [cosign](https://github.com/sigstore/cosign) and attaches its SBOM as a signed attestation; digests that already verify are skipped. Attaches `docker-compose.release.yml` with the digests of all images and `sbom.tar.gz` (one SPDX file per image) to the draft release. Unchanged images keep their digest, so the server does not recreate those containers.
6. With variable `DEPUTY_OCI_REPOSITORY`: pushes and signs the stack bundle for [magenx-deputy-go](#automatic-deploys-with-magenx-deputy-go).
7. Publishes the release, then moves the stack bundle tag (with `DEPUTY_OCI_REPOSITORY`).

`.github/workflows/build-test.yml` runs on every pull request (and by hand): it builds all 13 images from `.env.template` with placeholder values (`BRAND=ci`, `DOMAIN=ci.example.com`, local image refs, generated passwords), then runs steps 3 and 4. Nothing is pushed. It needs only the `DHI_USER` / `DHI_PAT` secrets, no `.env` and no `BUILD_IMAGES`. Pull requests from forks get no secrets and are skipped.

`.github/workflows/image-scan.yml` runs every night on the images of the latest release: checks the signatures and SBOM attestations and scans for CVEs published since the release. Findings go into one open issue with label `image-cve`, which is updated and commented when they change and closed on a clean run.

Repository setup:
- Commit `.env` with the shop settings. `nginx/templates` is in the repository: edit it there. Never commit `.env.secrets` unencrypted.
- Variable `BUILD_IMAGES=true`. Without it only the release is published, no images.
- Variable `BUILD_RUNNER`: `ubuntu-latest` (amd64, default) or `ubuntu-24.04-arm` (arm64), same arch as the server.
- Variable `BUILD_EPOCH` (optional, default `0`): bump it to rebuild all images on the next release. The fingerprint does not see unpinned downloads during the build (apt packages, n98-magerun2).
- Secrets `DHI_USER`, `DHI_PAT`: `dhi.io` login.
- Image registry (`scripts/ci_registry.sh`): variable `IMAGE_REGISTRY`, `<registry host>/<namespace>`, default `ghcr.io/<repository owner>` with the workflow token (`packages: write`). Docker Hub: `IMAGE_REGISTRY=docker.io/<namespace>` (one repository per image, `BRAND-<service>`, created on the first push with the namespace's default visibility), variable `REGISTRY_USERNAME` and secret `REGISTRY_PASSWORD`, an access token with write access to these repositories. The stack bundle (`DEPUTY_OCI_REPOSITORY`) must be on the same registry.
- No secret is built into the images: the release workflow generates throwaway passwords for its test run. A `BUILD_SECRETS` secret from an earlier release is no longer read and can be deleted.
- cosign key pair, once per repository (cosign from `bash scripts/install_tools.sh cosign`):
  ```
  cosign generate-key-pair
  ```
  Commit `cosign.pub` as `cosign/cosign.pub`. Store the content of `cosign.key` as secret `COSIGN_PRIVATE_KEY` and its password as secret `COSIGN_PASSWORD`, then delete `cosign.key`. The release stops before the build without them. Signatures are not written to the public Sigstore transparency log (`cosign/signing-config.json`): the key alone proves an image came from this workflow. To rotate, generate a new pair, replace both; the next release re-signs all images.
- Settings > Actions > General: allow GitHub Actions to create pull requests (release-please).
- Settings > General > Releases: enable release immutability, so a published release and its lock file cannot change.

### Environments
The images are built once from the master `.env` and run for every customer and environment (production, staging, ...). What differs per customer or environment is read when the containers start:

| File | Committed | Loaded on |
|---|---|---|
| `.env` | yes, platform or shop repository | every server: the master settings, the images are built from it |
| `.env.customer` | no, the customer's own repository | every server of the customer, after `.env`: only the values that differ, e.g. `DOMAIN` |
| `.env.staging` | yes | staging servers, after `.env.customer`: only the values that differ, e.g. `DOMAIN` |
| `.env.secrets` | no | every server, its own passwords |
| `custom/php.ini`, `custom/varnish.vcl` | no, the customer's own repository | every server of the customer, mounted read-only |

`STACK_ENV` (default `production`) names the server's environment. `docker.sh BRAND --env staging` writes `watch.code_tag: staging` and `stack.env_files` `.env`, `.env.customer`, `.env.staging`, `.env.secrets` to the deputy config: compose (`doco`) reads the files in that order and a later file wins. The scripts that source `.env` (`opensearch/os`, `rabbitmq/create_user.sh`, `opcache.sh`) load the same files, for the environment in `code_tag` of the deputy config (or `STACK_ENV` when set).

- `DOMAIN`, `MAGENTO_ROOT_PATH`, `CURRENT_SYMLINK`, `ADMIN_PATH`, `PROFILER`, `TIMEZONE`, `VARNISH_SECRET`, `custom/php.ini` and `custom/varnish.vcl` are not built into any image. For nginx, compose renders `server_name`, the shop domain, the CORS origin and the store code maps from `DOMAIN`, the document root from `MAGENTO_ROOT_PATH`/`CURRENT_SYMLINK`, and the profiler map keys from `PROFILER` at `up` (`configs` in `docker-compose.yml`, Docker Compose 2.23.1 or later). Compose cannot copy configs into a read-only container, so the one-shot service `runtime-config` (the nginx image, `nginx -v`) receives them, and the varnish secret, in the `nginx-runtime` and `varnish-runtime` volumes and exits (`Exited (0)` in `doco ps -a` is expected); nginx and varnish mount those volumes read-only and have no shell. It runs again on every `up`; a changed value recreates the containers that read it, no rebuild. `custom/php.ini` and `custom/varnish.vcl` are read-only bind mounts: after a change, `doco restart php cron varnish`. php-fpm reads `MAGENTO_ROOT_PATH`, `CURRENT_SYMLINK` and `TIMEZONE` from its environment in `php-fpm.conf` and `www.conf` (`${VAR}`), php `TIMEZONE` in its ini files, cron through `/bin/sh` in `/etc/crontab`, varnish `DOMAIN` and `PROFILER`, Magento (`app/etc/env.php`) `ADMIN_PATH`, which nginx does not use. The nginx, php, magento, cron, adminer and varnish images ship `/usr/share/zoneinfo`, compose sets `TZ` from `TIMEZONE`.
- A value built into an image (an `ARG` of a Dockerfile: `PHP_EXTENSION`, `PIE_MODULES`, ...) and `BRAND`, `IMAGE_REGISTRY`, `IMAGE_TAG`, which name the images, are the same for every customer and environment. `scripts/check_env_overrides.sh` fails the release and the stack deploy (deputy `pre_up_commands`) when `.env.customer` or `.env.staging` sets one.
- Outside this repository: point the staging host name at the staging server or load balancer, and set Magento's base URLs on the staging database to it.
- New environment: commit `.env.ENV`, then `docker.sh BRAND --env ENV` on its servers.

Deploy a release on a server by hand, without deputy (`.env.customer` and `.env.secrets` stay on the server, `docker login` to the image registry with a read-only token):
```
gh release download vX.Y.Z -p docker-compose.release.yml --clobber
bash scripts/verify_release.sh docker-compose.release.yml
docker compose -f docker-compose.yml -f docker-compose.release.yml pull
docker compose -f docker-compose.yml -f docker-compose.release.yml up -d --no-build
```
Roll back: download the lock file of the previous release and run the same commands.
`scripts/verify_release.sh` checks every image digest against `cosign/cosign.pub` and stops with a list of the images that fail; do not pull then. `docker.sh` installs cosign, on an existing server run `bash scripts/install_tools.sh cosign` once.

A CVE scan fails a release or opens the `image-cve` issue:
- update the base image digest or the package; for unpinned apt packages bump `BUILD_EPOCH`
- if the fix cannot be taken yet or the package is not used at runtime, add the CVE id to `.trivyignore` with the image, the reason and a review date

Which images contain a library, e.g. after a new CVE: download `sbom.tar.gz` from the release and search it, or read the SBOM attestation of an image:
```
gh release download vX.Y.Z -p sbom.tar.gz && tar -xzf sbom.tar.gz
jq -r '.packages[] | "\(.name) \(.versionInfo)"' php.spdx.json | grep -i openssl
cosign verify-attestation --key cosign/cosign.pub --insecure-ignore-tlog=true --type spdxjson <image@digest> | jq -r .payload | base64 -d | jq .predicate
```

### Automatic deploys with magenx-deputy-go
[magenx-deputy-go](https://github.com/magenxcommerce/magenx-deputy-go) (3.1.3 or later: stack manifest, `compose`, registry login for the image checks) runs the deploy commands above for every release, from the OCI registry (ghcr.io). It follows a moving tag (watch): the release workflow moves it, and that is the deploy. There is no webhook and no deploy secret: the cosign signatures are the trust anchor.

1. The `build` job packs the committed files of the release commit (`git archive`) plus `docker-compose.release.yml` into `stack_vX.Y.Z.tar.gz`. `.env.secrets`, `.env.customer` and `custom/` are never in the bundle. It pushes the bundle as the only layer of `<DEPUTY_OCI_REPOSITORY>:vX.Y.Z` (`crane append`, so the layer digest is the bundle sha256), annotated `org.opencontainers.image.version=vX.Y.Z`, and signs that manifest with the cosign key of the release workflow.
2. After the release is published, the `publish` job moves the tag `DEPUTY_OCI_TAG` (default `production`) to the release. Deputy (watch) checks that tag every few minutes and deploys the new release. New servers deploy it at their first start (`magenx-deputy-go bootstrap`, or the watch).
   - With variable `DEPUTY_URLS` (base URLs of the servers' deputy that the runners can reach, e.g. `http://10.1.0.4:8082`), the job asks each server to check now (`POST /check`). It waits until each server's `/status` reports the release, and fails when a server reports it as failed (`scripts/deputy_wait.sh`).
3. Deputy downloads the bundle and checks its sha256 and signature. It applies the bundle's `deputy-stack.yaml` (server files, generated secrets, Magento folders), verifies every image with cosign, pulls, switches `/opt/BRAND/stack/current` to `releases/vX.Y.Z` and runs `up -d --no-build --wait`. If `up` or its health check fails, it starts the previous release again.

Repository setup:
- Variable `DEPUTY_OCI_REPOSITORY`, a repository on the image registry such as `ghcr.io/<provider>/magento-stack` or `docker.io/<provider>/magento-stack`. The workflow logs in with the image registry login: `GITHUB_TOKEN` (`packages: write`) for ghcr.io, else `REGISTRY_USERNAME` and `REGISTRY_PASSWORD`. Optional `DEPUTY_OCI_TAG` (default `production`). An existing package needs write access for this repository (package settings, Manage Actions access).
- Optional variable `DEPUTY_URLS`: base URLs of the servers' deputy, space or comma separated, for the check and wait after the tag moved.
- Platform images: every customer server follows the same stack tag. For a staged rollout, give a few servers another tag (`watch.stack_tag: canary`) and move it first: `crane tag <DEPUTY_OCI_REPOSITORY>:vX.Y.Z canary`.

`docker.sh` sets up the server (Step 1). The stack part of the `/etc/magenx-deputy-go/config.yaml` it writes:
```yaml
oci:                                       # the shop's code
  username: <registry user>                # --code-registry-user, default --registry-user
  password_env: CODE_REGISTRY_PASSWORD
stack:
  enabled: true
  oci_repository: ghcr.io/<provider>/magento-stack   # pulled with the stack registry login below
  dir: /opt/BRAND/stack
  shared_dir: /opt/BRAND/stack/shared      # server files of deputy-stack.yaml, linked into every release
  manifest_roots: [/opt/BRAND]             # deputy-stack.yaml dirs may only be created below these
  project_name: BRAND                      # COMPOSE_PROJECT_NAME of .env: takes over the running containers
  env_files: [.env, .env.customer, .env.secrets]   # staging: [.env, .env.customer, .env.staging, .env.secrets]
  cosign_public_key: /etc/magenx-deputy-go/cosign.pub
  registry_username: <github user>
  exclude_services: [magento, cloudflared] # cloudflared: only with a tunnel token in .env.secrets
  profiles: []                             # e.g. [adminer]: deputy does not read COMPOSE_PROFILES
  pre_up_commands: ["bash scripts/check_env_overrides.sh"]
  confirm_services: [mariadb, opensearch]
```
- `cosign/cosign.pub` copied to `stack.cosign_public_key`: deputy never takes the key from the bundle it checks.
- Registry login for the pulls: `stack.registry` (the host of `--stack-repository`) with `stack.registry_username` and the token in `REGISTRY_PASSWORD` for the stack bundle and the images, `oci.username` with `CODE_REGISTRY_PASSWORD` for the shop's code (`deploy.oci_repository`), both in `/etc/magenx-deputy-go/env`. Read-only tokens; one token for both when the code is on the same registry.
- `deputy-stack.yaml` in the bundle lists what the stack needs on a server: the customer files and `.env.secrets` (in `stack.shared_dir`, linked into every release), the keys to generate, and the Magento folders with owner, mode and ACL. Deputy creates what is missing on every stack deploy and never overwrites a server file or a secret value. Compose resolves `./custom/php.ini` through the link, so the bind mounts work unchanged. Deputy does not fetch the customer repository: update `.env.customer` and `custom/` in `/opt/BRAND/stack/shared` (or `docker.sh --customer` on a new server), then `doco restart php cron varnish` from `/opt/BRAND/stack/current`.
- Code deploys (`deploy` in the config): `scripts/magento_db.sh` of the deployed stack is the leader's `pre_switch_commands`, see Step 3.
- `pre_up_commands` run in the new release before `up`: `check_env_overrides.sh` stops a release whose `.env.customer` or `.env.staging` sets a value built into the images.
- `confirm_services: [mariadb, opensearch]`: the watch does not deploy a new image of these. The first stack deploy of `docker.sh` confirms them (`bootstrap -confirm`): there is no data yet. The stack deploy fails with `needs confirmation`, and `GET /status` shows the release in `stack.failed_version`. Take a backup, then confirm on the server and restart the service. The restart clears the failed state: the release is now current, so nothing is deployed again.
  ```
  magenx-deputy-go bootstrap -skip-code -stack-tag production -confirm mariadb
  systemctl restart magenx-deputy-go
  ```
- One-off commands on the deployed release: `magenx-deputy-go compose run --rm magento cache:flush` (`doco run --rm magento cache:flush`). It adds the project, the lock file (`.env` has `IMAGE_TAG="local"`), the env files and profiles of the stack deploys; the code deploy commands use it too.
- Server installed with an older `docker.sh` (a clone in `/opt/BRAND/docker`): move `.env.customer`, `custom/` and `.env.secrets` to `/opt/BRAND/stack/shared`, then run the new `docker.sh` without `--install`. Do not run `doco up` in `/opt/BRAND/docker` afterwards: that clone is not updated, and it would start its older compose files under the same project name.

### Platform images
One provider builds one image set from one master `.env` and runs it for many customers. No customer value is built into an image, so every customer runs the same images. Customers differ only in files read at start, which the provider never builds:

| Customer file | What it holds |
|---|---|
| `.env.customer` | `DOMAIN`, `TIMEZONE`, `HOST_PRIVATE_IP` / `HOST_PRIVATE_PORT`, sizes, `COMPOSE_PROFILES`: overrides of the master `.env` |
| `custom/php.ini` | php settings and extensions to load, `extension=imagick`, read last by php, magento and cron (`conf.d/zzz-runtime.ini`) |
| `custom/varnish.vcl` | VCL included by `default.vcl` before its own subroutines: a `sub vcl_recv` there runs first |
| `.env.secrets` | passwords and keys of the server, generated by deputy from `deputy-stack.yaml` |

**Platform repository** (the provider's fork of this repository, built by `release.yml`):
- Master `.env` committed with `BRAND` set to the platform name, any name, e.g. `magento`. Images are `ghcr.io/<provider>/magento-<service>`. On every customer server `BRAND` also names `/opt/magento`, the database, users, queue vhost and cache prefixes. They are the same on every server and never meet each other.
- Everything built into the images is the same for every customer: base images, `PHP_EXTENSION`, `PIE_MODULES`, `nginx/templates` and the varnish `default.vcl`.
- `PHP_EXTENSION_OPTIONAL`, `PIE_MODULES_OPTIONAL` and `PHP_BUILD_PACKAGES`: extensions any customer may need. They are built into the php, magento and cron images but not loaded. A customer loads one with `extension=NAME` in `custom/php.ini`, or `zend_extension=NAME` for a Zend extension such as xdebug. Keep this list to what customers ask for: every extension in it is scanned and patched, loaded or not.
- `.env.customer` and `custom/` are in `.gitignore`: the platform repository holds no customer.

**Customer repository** (one per customer, no Dockerfiles): `.env.customer`, optional `.env.ENV`, `custom/php.ini`, `custom/varnish.vcl`. Start from `.env.customer.template` and `custom.template/`.

**Customer server** (`/opt/magento/stack`): `docker.sh magento --customer <checkout of the customer repository> ...` (Step 1), deputy follows the platform's stack tag.
- `scripts/check_env_overrides.sh` (deputy `pre_up_commands`): `.env.customer` cannot set a value built into the images or `BRAND`, `IMAGE_REGISTRY`, `IMAGE_TAG`.
- `custom/` is readable by the containers through an ACL for host UID `165532` (userns-remap), set by deputy from `deputy-stack.yaml` on every stack deploy. Its default entries cover files added or replaced later (editors, copies).
- A missing `custom/php.ini` or `custom/varnish.vcl` stops the container (`bind source path does not exist`), and docker creates no empty directory in its place.
- After a change to `custom/`: `doco restart php cron varnish`. Check the VCL with `doco exec varnish varnishadm vcl.list`. A compile error stops varnish, and `doco logs varnish` shows it.
- The server pulls the platform images and needs read access to the platform repositories (a read-only token). It does not log in to `dhi.io`.
- Deploys: [magenx-deputy-go](#automatic-deploys-with-magenx-deputy-go) follows the platform's stack tag. By hand, with the platform release's lock file:
  ```
  gh release download vX.Y.Z -R <provider>/<platform-repo> -p docker-compose.release.yml --clobber
  bash scripts/verify_release.sh docker-compose.release.yml
  docker compose -f docker-compose.yml -f docker-compose.release.yml pull
  docker compose -f docker-compose.yml -f docker-compose.release.yml up -d --no-build
  ```

**A customer needs something the platform images do not have** (an extension outside the optional list, a patched module): give that customer a small overlay image `FROM ghcr.io/<provider>/magento-php:X.Y.Z` in their customer repository, and rebuild it when the platform tag changes. Do not fork the platform Dockerfiles per customer.

**Upgrading a server installed before platform images:**
1. `.env.secrets` has no `VARNISH_SECRET`. Compose stops with `environment variable "VARNISH_SECRET" required by secret`. Deputy generates it on the next stack deploy (`deputy-stack.yaml`), and keeps every other password. By hand:
   ```
   echo "VARNISH_SECRET=$(head -c 500 /dev/urandom | tr -dc 'a-zA-Z0-9' | fold -w 40 | head -n 1)" >> .env.secrets
   ```
2. Customer files: deputy creates `.env.customer` and `custom/` from the templates when missing. Every line of the new `.env.customer` is a comment, so the server keeps the settings of its `.env`.
3. The one-shot `nginx-runtime` is now `runtime-config`. Remove the old container with `doco up -d --remove-orphans`.
4. The valkey cache listens on `cache:6379`, no longer `6380`. Magento's `app/etc/env.php` still has the old port: set it, then flush the cache (it is volatile, nothing is lost):
   ```
   doco run --rm magento setup:config:set --cache-backend-redis-port=6379 -n
   doco run --rm magento cache:flush
   ```
5. The port variables (`NGINX_PORT`, `VARNISH_PORT`, `MARIADB_PORT`, `VALKEY_*_PORT`, `RABBITMQ_*PORT`, `OPENSEARCH_PORT`, `IMGPROXY_PORT`, `IMGPROXY_BIND`, `PHP_FPM*`, `RESOLVER`) are gone: the ports are fixed (see [SECURITY-AND-FOLDERS.md](SECURITY-AND-FOLDERS.md)). Old lines in `.env` are ignored.

<br />

# :hammer_and_wrench: Stack components in use
Docker Hardened Images - https://hub.docker.com/hardened-images/catalog  
Versions below match `.env.template`, images are pinned by digest and updated by Renovate.
- [x] [MariaDB 12.3 LTS](https://hub.docker.com/hardened-images/catalog/dhi/mariadb) - high performing open source relational database, forked from MySQL.
- [x] [Nginx 1.31](https://hub.docker.com/hardened-images/catalog/dhi/nginx) - web server and reverse proxy, with zstd module.
- [x] [PHP 8.4](https://hub.docker.com/hardened-images/catalog/dhi/php) - PHP-FPM, Magento CLI with Composer 2 and n98-magerun2 (8.5 optional).
- [x] [Varnish 9](https://hub.docker.com/hardened-images/catalog/dhi/varnish) - HTTP accelerator, full page cache, with vmod_dynamic.
- [x] [OpenSearch 3](https://hub.docker.com/hardened-images/catalog/dhi/opensearch) - search and analytics engine, with ICU and phonetic analysis plugins.
- [x] [Valkey 9](https://hub.docker.com/hardened-images/catalog/dhi/valkey) - key-value store, separate `cache` and `session` instances.
- [x] [RabbitMQ 4](https://hub.docker.com/hardened-images/catalog/dhi/rabbitmq) - multi-protocol messaging broker for Magento queues.
- [x] [imgproxy 4](https://github.com/imgproxy/imgproxy) - fast image resizing and conversion (webp / avif) from `pub/media`.
- [x] [Supercronic](https://github.com/aptible/supercronic) - crontab-compatible job runner, designed for containers.
- [x] [cloudflared](https://hub.docker.com/hardened-images/catalog/dhi/cloudflared) - Cloudflare Tunnel client, private admin access behind Cloudflare Access.
- [x] [Adminer](https://www.adminer.org) - MariaDB web UI, MySQL-only release on the php-fpm image (profile `adminer`).
  
<br />

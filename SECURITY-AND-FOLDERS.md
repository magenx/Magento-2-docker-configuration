# Security and Mounted Folders Structure

## Security Features

### 1. **User Namespace Remapping**
- Docker daemon configured with `userns-remap: default`
- Automatically creates `dockremap` user with UID/GID mapping
- Containers run with remapped UIDs (10xxxx range) for isolation
- Configured in `/etc/docker/daemon.json`

### 2. **Container User Isolation**
The hardened images run as the non-root user `65532` (`DHI_STACK_UID`), host UID `165532` through userns-remap.

Fixed ports, the same on every server, inside the docker networks only unless noted (not settings in `.env`):
- **varnish**: `varnish:80`, published on `HOST_PRIVATE_IP:HOST_PRIVATE_PORT`; admin `varnish:6082`
- **nginx**: `nginx:80` (shop, behind varnish), `nginx:8081` (private admin vhost, cloudflared)
- **php-fpm**: `php:9000`, **adminer**: `adminer:9000`
- **mariadb**: `mariadb:3306`, backend network only, not published on the host
- **valkey**: `cache:6379`, `session:6379` (two containers, two host names)
- **rabbitmq**: `rabbitmq:5672`, management `rabbitmq:15672`
- **opensearch**: `opensearch:9200`
- **imgproxy**: `imgproxy:4593`

### 3. **Network Segmentation**
Two isolated Docker networks:
- **frontend**: Public-facing services (nginx, varnish, cache, session, rabbitmq, imgproxy, cron, cloudflared; adminer with the `adminer` profile)
- **backend**: Database and search services (mariadb, opensearch, php, cron, magento; adminer with the `adminer` profile)
- **cloudflared** (starts with the stack): joins frontend and connects outbound to Cloudflare. Nothing is published on the host; its hostname to `nginx:8081` (Magento admin, `/rabbitmq/`, `/mariadb/`) and the Cloudflare Access applications in front of it are set in the Zero Trust dashboard

### 4. **Password Security**
- Random 32-character passwords generated for all services (alphanumeric + special chars: `%&?`)
- Random 6-character admin path
- 12-character random profiler token
- MariaDB root password auto-generated and logged once
- All passwords, Magento keys and random paths stored in `.env.secrets` (mode `600`, in `.gitignore`), settings in `.env`

### 5. **File System Permissions**
**Data directories** (read-write for service users):
```
UID:UID ownership with 2770 permissions
ACL: u:UID:rwX,g:UID:rwX,o::-
```

**Application directories**:
- **Releases**: Magento UID (rwX), PHP GID (r-X), Nginx UID (r-X)
- **Shared/Public**: Magento UID (rwX), PHP GID (rwX), Nginx UID (r-X)
- **Media**: Additional ImgProxy UID read access (r-X)

### 6. **Container Security Hardening**
- **ulimits**: Increased file descriptors (65536) and memlock (-1)
- **capabilities**: all dropped (`cap_drop: ALL`), `no-new-privileges:true`
- **read-only root filesystem**: `read_only: true` on all containers, writable paths are volumes or tmpfs only. The one exception is the one-shot `runtime-config` (no network, exits after `nginx -v`): compose copies the per-customer and per-environment nginx settings (`DOMAIN`) and the varnish secret (`VARNISH_SECRET`, owner `DHI_STACK_UID`, mode 0400) into its volumes, which compose cannot do in a read-only container; nginx and varnish mount those volumes read-only
- **customer files**: `custom/php.ini` and `custom/varnish.vcl` are read-only bind mounts into php, magento, cron and varnish, readable through an ACL for host UID `165532` only (`deputy-stack.yaml`)
- **no secrets in images**: every password, key and the varnish secret come from `.env.secrets` at start, an image pulled by anyone holds none
- **pids_limit**: `CONTAINER_PIDS_LIMIT` (default 1024) processes per container
- **read-only mounts**: Application code mounted read-only for nginx and php-fpm
- **tmpfs**: `/tmp` on every container (owner `DHI_STACK_UID`, mode 1770), Varnish working dir (256MB, mode 1770)
- **no privileged mode**: All containers run unprivileged

### 7. **Service Security Configuration**
- **PHP**: `expose_php=Off`, `display_errors=Off`, opcache enabled
- **Redis**: Password protected, maxmemory policies, lazyfree enabled
- **OpenSearch**: security plugin disabled (no TLS, users or passwords, nothing secret in the image), demo config off. Holds the catalog index only and is on the `backend` network: php, magento, cron and adminer reach it, never nginx, varnish, imgproxy or cloudflared
- **RabbitMQ**: Custom vhost, user authentication required
- **Varnish**: ACL for PURGE requests (internal networks only), X-Powered-By/Server headers removed

### 8. **Health Checks**
Containers monitored with health checks:
- **MariaDB**: Connection, InnoDB initialization, buffer pool status
- **Redis Session**: Ping with authentication
- **Varnish**: Admin ping
- **ImgProxy**: Built-in health endpoint
- **OpenSearch**: Cluster health yellow or green

### 9. **Logging**
- Syslog driver for centralized logging
- Non-blocking mode to prevent container hangs
- Tagged with container names: `[ {{.Name}} ]`

### 10. **Image Security**
- Official images used with SHA256 digest pinning
- Images from: Docker Hub, GitHub Container Registry (ghcr.io)
- Built, Trivy-scanned and smoke tested in GitHub Actions, pushed to the image registry (ghcr.io or Docker Hub), every digest signed with cosign with a signed SPDX SBOM attestation; the server verifies signatures before it pulls (`scripts/verify_release.sh`, or magenx-deputy-go)
- Debian Trixie-slim base for PHP/Magento containers
- Alpine-based images for Nginx, Redis, Varnish, RabbitMQ

---

## Mounted Folders Structure

Service data (MariaDB, OpenSearch, Valkey, RabbitMQ, nginx logs and cache) is in docker named volumes (`docker volume ls`), not under `/opt/magenx/`.

### Root Directory: `/opt/magenx/`

```
/opt/magenx/
├── magento/                           # Magento application root
│   ├── public/                        # Public web root symlink
│   │   └── current -> releases/202509182334  # Symlink to active release
│   ├── releases/                      # Deployment releases (atomic deploys)
│   │   └── 202509182334/             # Timestamped release directory
│   │       ├── app/
│   │       ├── bin/
│   │       ├── vendor/
│   │       ├── app/etc/env.php -> env.php.dist  # php/config/cli/env.php of the stack: connections and keys from the environment
│   │       └── ...                    # Full Magento installation
│   └── shared/                        # Shared data across releases (deputy-stack.yaml dirs, deputy shared_links)
│       ├── var/                       # Runtime data (logs, cache, tmp)
│       │   └── tmp/                   # Upload and temp directory
│       └── pub/media/                 # User-uploaded media files
│
└── stack/                             # Stack releases deployed by magenx-deputy-go
    ├── current -> releases/v1.2.3     # The running stack: run doco here
    ├── releases/
    │   └── v1.2.3/                    # Signed stack bundle: docker-compose.yml, .env, docker-compose.release.yml, ...
    │       ├── .env.customer -> ../../shared/.env.customer
    │       ├── .env.secrets -> ../../shared/.env.secrets
    │       └── custom -> ../../shared/custom
    └── shared/                        # Server files of deputy-stack.yaml, kept across releases
        ├── .env.customer              # Customer settings (DOMAIN, ...)
        ├── .env.secrets               # Passwords, Magento keys, random paths (600)
        └── custom/                    # php.ini, varnish.vcl (ACL for 165532)
```

### Container Mount Points

#### PHP Container
```yaml
volumes:
  - ${MAGENTO_ROOT_PATH}/public:${MAGENTO_ROOT_PATH}/public:ro           # Read-only code
  - ${MAGENTO_ROOT_PATH}/shared/var:${MAGENTO_ROOT_PATH}/shared/var      # Read-write runtime
  - ${MAGENTO_ROOT_PATH}/shared/pub/media:${MAGENTO_ROOT_PATH}/shared/pub/media  # Read-write media
  - ${MAGENTO_ROOT_PATH}/releases:${MAGENTO_ROOT_PATH}/releases          # Read-write releases
  - ./custom/php.ini:/etc/php/runtime/runtime.ini:ro               # customer php settings, conf.d/zzz-runtime.ini
```

#### Nginx Container
```yaml
volumes:
  - ${MAGENTO_ROOT_PATH}/public:${MAGENTO_ROOT_PATH}/public:ro           # Read-only code
  - ${MAGENTO_ROOT_PATH}/shared/var:${MAGENTO_ROOT_PATH}/shared/var:ro   # Read-only runtime
  - ${MAGENTO_ROOT_PATH}/shared/pub/media:${MAGENTO_ROOT_PATH}/shared/pub/media:ro  # Read-only media
  - ${MAGENTO_ROOT_PATH}/releases:${MAGENTO_ROOT_PATH}/releases:ro       # Read-only releases
  - nginx-logs:/var/log/nginx                                     # Logs (named volume)
  - nginx-cache:/var/cache/nginx                                  # Cache (named volume)
  - nginx-runtime:/etc/nginx/runtime:ro                           # DOMAIN settings, written by runtime-config
```

#### Magento Container (CLI/Deployment)
```yaml
volumes:
  - ${MAGENTO_ROOT_PATH}/public:${MAGENTO_ROOT_PATH}/public              # Read-write code
  - ${MAGENTO_ROOT_PATH}/shared/var:${MAGENTO_ROOT_PATH}/shared/var      # Read-write runtime
  - ${MAGENTO_ROOT_PATH}/shared/pub/media:${MAGENTO_ROOT_PATH}/shared/pub/media  # Read-write media
  - ${MAGENTO_ROOT_PATH}/releases:${MAGENTO_ROOT_PATH}/releases          # Read-write releases
  - ./custom/php.ini:/etc/php/runtime/runtime.ini:ro               # customer php settings, conf.d/zzz-runtime.ini
```

#### Cron Container
```yaml
volumes:
  - ${MAGENTO_ROOT_PATH}/public:${MAGENTO_ROOT_PATH}/public              # Read-write code
  - ${MAGENTO_ROOT_PATH}/shared/var:${MAGENTO_ROOT_PATH}/shared/var      # Read-write runtime
  - ${MAGENTO_ROOT_PATH}/shared/pub/media:${MAGENTO_ROOT_PATH}/shared/pub/media  # Read-write media
  - ${MAGENTO_ROOT_PATH}/releases:${MAGENTO_ROOT_PATH}/releases          # Read-write releases
  - ./custom/php.ini:/etc/php/runtime/runtime.ini:ro               # customer php settings, conf.d/zzz-runtime.ini
```

#### Varnish Container
```yaml
volumes:
  - varnish-runtime:/etc/varnish/runtime:ro                       # secret, written by runtime-config
  - ./custom/varnish.vcl:/etc/varnish/custom.vcl:ro                # customer VCL, included by default.vcl
```

#### ImgProxy Container
```yaml
volumes:
  - ${MAGENTO_ROOT_PATH}/shared/pub/media:${MAGENTO_ROOT_PATH}/shared/pub/media:ro  # Read-only media
```

#### MariaDB Container
```yaml
volumes:
  - mariadb:/var/lib/mysql                                        # Database files (named volume)
  - ./mariadb/config:/etc/mysql/conf.d:ro               # Read-only config
```

#### OpenSearch Container
```yaml
volumes:
  - opensearch:/usr/share/opensearch/data                         # Data files (named volume)
  - opensearch-logs:/usr/share/opensearch/logs                    # Logs (named volume)
```

#### Redis (Cache/Session) Containers
```yaml
volumes:
  - valkey-cache:/data                                            # Cache persistence (named volume)
  - valkey-session:/data                                          # Session persistence (named volume)
```

#### RabbitMQ Container
```yaml
volumes:
  - rabbitmq:/var/lib/rabbitmq                                    # Queue data (named volume)
```

#### Varnish Container
```yaml
volumes:
  - type: tmpfs                                          # Volatile cache
    target: /var/lib/varnish/varnishd:exec
    tmpfs:
      size: 64m
      mode: 1770
```

---

## Environment Variables (`.env`)

### Paths
- `DOCKER_CONFIG_ROOT`: `/opt/magenx` (default)
- `MAGENTO_ROOT_PATH`: `${DOCKER_CONFIG_ROOT}/magento`
- `CURRENT_SYMLINK`: `public/current` (active deployment)

### Security Tokens
- Generated by magenx-deputy-go from `deputy-stack.yaml`, once, when missing or empty, never changed afterwards
- Stored in `.env.secrets` (`/opt/BRAND/stack/shared`, mode 600), loaded with `.env` and `.env.customer`
- Includes: Valkey, RabbitMQ, MariaDB passwords, admin path, profiler key, varnish secret, `CRYPT_KEY`, `GRAPHQL_ID_SALT`
- Admin path randomized; RabbitMQ and Adminer only on the private admin hostname behind Cloudflare Access

---

## Key Security Notes

1. **Principle of Least Privilege**: Each container runs with minimal necessary permissions
2. **Defense in Depth**: Multiple layers (user namespaces, UIDs, networks, ACLs)
3. **Immutable Infrastructure**: Code mounted read-only where possible
4. **Secrets Management**: Passwords generated randomly and stored securely
5. **Network Isolation**: Services only exposed to required networks
6. **File System Protection**: ACLs enforce strict access control
7. **Container Hardening**: No privileged containers, minimal capabilities
8. **Logging**: Centralized syslog for security monitoring
9. **Image Verification**: SHA256 digest pinning prevents supply chain attacks
10. **Health Monitoring**: Automated health checks detect compromised services

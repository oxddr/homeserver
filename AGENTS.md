# AGENTS.md

Guidance for coding agents working in this homeserver Ansible repository.

## Overview

This repository configures a Debian-based ZFS + Docker homeserver using Ansible (`connection: local`, `become: yes`, `become_user: root`).

- Entrypoint: `playbook.yaml`
- Public variables: `vars/main.yaml`
- Encrypted secrets (Ansible Vault): `vars/vault.yaml`
- Generated Docker Compose projects: `services/<name>/docker-compose.yml` (gitignored via `/services/`)

## Common Commands

Defined in `Makefile`:

- `make run` — run the full playbook (`ansible-playbook playbook.yaml --diff --vault-password-file ansible.pass`)
- `make infra` — run only infrastructure roles (`--tags infra`)
- `make services` — run only service roles (`--tags services`)
- `make tag tags=<tag>` — run a single role/task tag (e.g. `make tag tags=silverbullet`)
- `make secret` — edit `vars/vault.yaml` via `ansible-vault`

### Local Validation Notes

`ansible.pass` and the `community.docker` Ansible collection live on the homeserver, not necessarily on a dev laptop. When validating changes locally without them:

- Parse modified YAML files (`playbook.yaml`, role task files) with PyYAML.
- Render Jinja2 `docker-compose.yml` templates against `vars/main.yaml` (plus dummy `vault_*` values) and verify the rendered output parses as valid YAML.

Never commit `ansible.pass`, `.env`, or plaintext secrets.

## Storage & ZFS Snapshot/Backup Policy

The main ZFS pool is `tank` (`zfs.pool_name`), configured in `roles/infra/zfs/tasks/main.yaml`. Choose volume host paths carefully based on snapshot frequency:

| Host Path / Variable | ZFS Auto-Snapshots | Off-Pool Backup (`zfs-backup.sh`, every 30m) | Intended Use |
| --- | --- | --- | --- |
| `{{ docker.personal_dir }}` (`/tank/personal/shared`), `/tank/personal/*` | `frequent`, `hourly`, `daily`, `weekly`, `monthly` | Yes (`tank/personal`) | User data & files (notes, documents, books, audiobooks, Nextcloud data) |
| `{{ docker.data_dir }}` (`/tank/docker/data`) | `weekly`, `monthly` only | Yes (`tank/docker`) | App configs, databases, Redis, search/metadata caches |
| `/tank/local/*` | Disabled | No | Ephemeral/local-only files |

## Users, Permissions & Docker Conventions

- Service user: `docker.user` (`srv`, member of `family` group) with `docker.PUID` (`1002`) and `docker.PGID` (`1003`).
- Timezone: `docker.tz` (`Europe/Warsaw`).
- Shared Samba folders group: `shared_folders_group` (`family`).
- Create service host directories with `owner: "{{ docker.user }}"` and `group: "{{ docker.user }}"` (unless a container requires a specific owner, e.g. `www-data` for Nextcloud or `group: "{{ shared_folders_group }}"` for Samba-shared consume folders).
- Start containers with `community.docker.docker_compose_v2` pointing `project_src` at `services/<name>`.
- Watchtower (`roles/infra/watchtower/templates/docker-compose.yml`) runs daily to auto-update containers using `:latest` tags.
- Use Compose v2 external network syntax (`external: true`) in new templates rather than the legacy `external: { name: ... }` form still present in older roles (`nextcloud`, `wireguard`).

## Reverse Proxy (Traefik v3)

Traefik v3 (`roles/infra/traefik/`) handles all HTTPS termination and routing:

- Entrypoints: `http` (`:80`, redirects to `https`) and `https` (`:443`).
- TLS: Let's Encrypt DNS-01 challenge via OVH (`certresolver=letsencrypt`).
- Docker provider: `exposedByDefault = false`, attached to external network `{{ docker.network }}` (`proxynet`).
- HTTP/2 over HTTPS and SSE (`text/event-stream`) flushing work out of the box (no global buffering or compression middleware is enabled).

Standard pattern for exposing a web service at `<name>.{{ vault_domain.name }}` (no host `ports:` mapping needed unless direct non-HTTP ports are required):

```yaml
networks:
  {{ docker.network }}:
    external: true
  default:
    driver: bridge

services:
  <name>:
    image: ...
    container_name: <name>
    restart: unless-stopped
    networks:
      - default
      - "{{ docker.network }}"
    labels:
      - "traefik.enable=true"
      - "traefik.http.routers.<name>.rule=Host(`<name>.{{ vault_domain.name }}`)"
      - "traefik.http.routers.<name>.entrypoints=https"
      - "traefik.http.routers.<name>.tls=true"
      - "traefik.http.routers.<name>.tls.certresolver=letsencrypt"
      - "traefik.http.services.<name>.loadbalancer.server.port=<container_port>"
```

## Role Organization

Roles are split into two subdirectories configured via `roles_path = roles/infra:roles/services` in `ansible.cfg`:

- **Infrastructure roles** (`roles/infra/<name>/`): `zfs`, `samba`, `docker`, `traefik`, `watchtower`. Tagged `[infra, <name>]` in `playbook.yaml`.
- **Service roles** (`roles/services/<service>/`): `whoami`, `pihole`, `calibre`, `audiobookshelf`, `joplin-server`, `paperless`, `nextcloud`, `wireguard`, `omada`, `silverbullet` (plus unregistered `tailscale`). Tagged `[services, <tag>]` in `playbook.yaml`.
  - `roles/services/<service>/tasks/main.yaml` — create host directories, create `services/<service>`, template `docker-compose.yml`, run `community.docker.docker_compose_v2`.
  - `roles/services/<service>/templates/docker-compose.yml` — Jinja2 template for the compose file.
  - Register in `playbook.yaml` under `roles:` with `tags: [services, <service>]`.

## Vault Variables

Known encrypted variables referenced across templates (stored in `vars/vault.yaml`):

- `vault_domain.name`, `vault_domain.letsencrypt_email`
- `vault_ovh.application_key`, `vault_ovh.application_secret`, `vault_ovh.consumer_key`
- `vault_pushover.token`, `vault_pushover.user`
- Service-specific: `vault_pihole_webpassword`, `vault_paperless.admin.password`, `vault_paperless.secret_key`, `vault_nextcloud.mysql_root_password`, `vault_nextcloud.mysql_password`, `vault.wireguard.password_hash`

## Service-Specific Gotchas

- **SilverBullet (`roles/services/silverbullet/`)**: Mounts `{{ docker.personal_dir }}/silverbullet` directly to `/data` (not `/space`, which is deprecated). Do not pre-mount a subdirectory such as `/data/spaces` inside `/data` on first boot — SilverBullet detects any non-hidden entry in `/data` without `spaces.json` as a legacy single-space migration rather than starting the first-run setup wizard. Uses `:latest` (includes headless Chromium for the Runtime API, started lazily on demand).

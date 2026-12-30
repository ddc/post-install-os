# DietPi Ansible Playbook

Automated configuration for DietPi (Raspberry Pi) using Ansible.

## Prerequisites

- DietPi installed on Raspberry Pi
- SSH access to the Pi
- Ansible installed on your control machine
- Ansible collections used by the playbook: `ansible-galaxy collection install -r requirements.yml`

## Quick Start

```bash
cd dietpi/ansible

# Test connection first
ansible -i inventory.yml raspberrypi -m ping -k

# Run entire playbook (initial setup)
ansible-playbook -i inventory.yml playbook.yml -k

# Run entire playbook and clean deploy specific containers (wipes data, volumes, networks)
ansible-playbook -i inventory.yml playbook.yml -e 'containers_clean_on_deploy=["pihole"]'
```

The `-k` flag tells Ansible to prompt for the SSH password. Without it, Ansible only tries key-based authentication.

---

## Tag-Based Deployment

Use tags to run specific parts of the playbook. Tags automatically include their dependencies.

### Common Usage Patterns

```bash
cd dietpi/ansible

# Initial setup (base system + security)
ansible-playbook -i inventory.yml playbook.yml --tags base,security

# Install Docker only (no containers)
ansible-playbook -i inventory.yml playbook.yml --tags docker

# Deploy / update a specific container (auto-includes docker install if needed)
ansible-playbook -i inventory.yml playbook.yml --tags pihole
ansible-playbook -i inventory.yml playbook.yml --tags postgres
ansible-playbook -i inventory.yml playbook.yml --tags mariadb
ansible-playbook -i inventory.yml playbook.yml --tags mongodb
ansible-playbook -i inventory.yml playbook.yml --tags kafka
ansible-playbook -i inventory.yml playbook.yml --tags netdata
ansible-playbook -i inventory.yml playbook.yml --tags portainer
ansible-playbook -i inventory.yml playbook.yml --tags finances

# Clean deploy Pi-hole (wipes data, volumes, networks)
ansible-playbook -i inventory.yml playbook.yml --tags pihole -e 'containers_clean_on_deploy=["pihole"]'

# Update security configuration only
ansible-playbook -i inventory.yml playbook.yml --tags security

# Run specific role
ansible-playbook -i inventory.yml playbook.yml --tags network
ansible-playbook -i inventory.yml playbook.yml --tags openssh

# Pi-hole specific operations
ansible-playbook -i inventory.yml playbook.yml --tags pihole_cleanup
ansible-playbook -i inventory.yml playbook.yml --tags pihole_blocklists
```

### Available Tags

#### Base System
- `base` - Run all base system setup (network, system, users)
- `network` - Network configuration only
- `system` - System packages and updates only
- `users` - User management only

#### Containers
Compose-based containers share one deploy flow (see Role Structure). On first run it deploys fresh;
on subsequent runs it invokes the container's `update_<name>.sh` script
(backup → pull → restart → prune old images).

- `docker` - Install Docker engine + docker-compose plugin only
- `dnsproxy` - Deploy / update the DNS-over-HTTPS proxy (Pi-hole's encrypted upstream)
- `pihole` - Deploy / update Pi-hole (includes sqlite3, blocklists, db maintenance; pulls in `dnsproxy`)
- `postgres` - Deploy / update PostgreSQL (handles major version upgrades safely)
- `mariadb` - Deploy / update MariaDB (with pre-upgrade backup)
- `mongodb` - Deploy / update MongoDB (blocks non-sequential major upgrades)
- `kafka` - Deploy / update Kafka
- `netdata` - Deploy / update Netdata
- `portainer` - Deploy / update Portainer
- `homeassistant` - Deploy / update Home Assistant
- `finances` - Deploy / update Finances app

**Note**: All container tags auto-include the `docker` role (idempotent — only installs Docker if it's not already present).

#### Security
- `security` - Run all security hardening (openssh + firewall)
- `openssh` - SSH configuration and hardening only
- `firewall` - Firewall rules only

#### Specialized
- `pihole_cleanup` - Clean up Pi-hole database (prune old queries)
- `pihole_blocklists` - Sync Pi-hole blocklists
- `cleanup_dietpi` - Remove default dietpi user
- `cleanup` - Remove unused packages
- `reboot` - Reboot system

---

## Playbook Roles Order

| Order | Role        | Purpose                          | Dependencies                      |
|-------|-------------|----------------------------------|-----------------------------------|
| 1     | network     | Network configuration            | None                              |
|       |             | • Static IPv4 (no DHCP client)   |                                   |
|       |             | • Host DNS → upstream resolvers  |                                   |
|       |             | • Configure static IPv6          |                                   |
| 2     | system      | Base system setup                | network                           |
|       |             | • Update package cache & upgrade |                                   |
|       |             | • Install initial packages       |                                   |
|       |             | • Update DietPi                  |                                   |
|       |             | • Set hostname                   |                                   |
| 3     | users       | User management                  | system                            |
|       |             | • Create new user                |                                   |
|       |             | • Set up shell & home directory  |                                   |
|       |             | • Upload common scripts          |                                   |
| 4     | openssh     | SSH hardening                    | users                             |
|       |             | • Configure SSH port & security  |                                   |
|       |             | • Add SSH public keys            |                                   |
|       |             | • Strong encryption settings     |                                   |
| 5     | firewall    | Base firewall setup              | openssh                           |
|       |             | • Install UFW                    |                                   |
|       |             | • Default deny incoming          |                                   |
|       |             | • Allow SSH                      |                                   |
|       |             | • Enable firewall                |                                   |
| 6     | docker      | Docker runtime installation      | users                             |
|       |             | • Install Docker                 |                                   |
|       |             | • Add user to docker group       |                                   |
|       |             | • Install docker-compose plugin  |                                   |
| 7     | <container> | Per-container deploy/update      | docker, firewall                  |
|       |             | • Upload compose + scripts       |                                   |
|       |             | • Start fresh or run update_*.sh |                                   |
|       |             | • Add own UFW port rules         |                                   |
|       |             | • pihole: also does sqlite3,     |                                   |
|       |             |   blocklists, db prune, and      |                                   |
|       |             |   points upstream at dnsproxy    |                                   |
|       |             | • dnsproxy: DoH upstream, runs   |                                   |
|       |             |   before pihole (loopback only)  |                                   |
|       |             | • (dnsproxy, pihole, postgres,   |                                   |
|       |             |   mariadb, mongodb, kafka,       |                                   |
|       |             |   netdata, portainer,            |                                   |
|       |             |   homeassistant, discordbot,     |                                   |
|       |             |   finances)                      |                                   |

---

## TLS Certificate

One certificate covers every web container, so only one CA has to be imported in the browser.

1. Edit `group_vars/all/certs.yml`: validity, names, IP addresses, subject, key sizes. The Pi's
   address comes from `dietpi_host` in `group_vars/all/connection.yml`, which must be an IP address.
   `certs_subject_base` applies to the CA only.
2. Create the certificate:

   ```bash
   cd dietpi/ansible
   ./certs/create_tls_certs.sh
   ```

3. Import `certs/rpi_ca.crt` in the browser as a trusted authority.
4. Deploy the containers. Pi-hole uses port 443 and Finances defaults to it too, so set
   `FRONTEND_PORT=8443` in `roles/finances/files/.env.prod`. If Finances already runs on 443,
   deploy it before Pi-hole:

   ```bash
   ansible-playbook -i inventory.yml playbook.yml --tags finances
   ansible-playbook -i inventory.yml playbook.yml --tags pihole
   ansible-playbook -i inventory.yml playbook.yml --tags portainer,netdata,homeassistant
   ```

| Service        | Address                       | Port setting                                      |
|----------------|-------------------------------|---------------------------------------------------|
| Pi-hole        | `https://<pi-ip>/`            | `WEBPORT_HTTPS`; `WEBPORT` (80) redirects to it   |
| Finances       | `https://<pi-ip>:8443`        | `FRONTEND_PORT`                                   |
| Portainer      | `https://<pi-ip>:9443`        | `PORTAINER_HTTPS_PORT`                            |
| Netdata        | `https://<pi-ip>:19999`       | `NETDATA_PORT`                                    |
| Home Assistant | `https://<pi-ip>:8123`        | `HA_PORT`                                         |

What each run of the script replaces:

| Command                            | `rpi_server.*` | `rpi_ca.*` | Import in browsers again |
|------------------------------------|----------------|------------|--------------------------|
| `create_tls_certs.sh`              | replaced       | kept       | no                       |
| `create_tls_certs.sh --new-ca`     | replaced       | replaced   | yes                      |
| `create_tls_certs.sh`, no CA files | created        | created    | yes                      |

If only one of the two CA files is missing, the script stops and changes nothing.

- `rpi_ca.crt` (`certs_ca_days`) is the one browsers trust. `rpi_server.crt` (`certs_server_days`) is the one the
  containers present. It cannot outlive the CA, and Apple devices limit it to 825 days.
- **TLS 1.3 only:** Pi-hole, Netdata, Finances and Home Assistant.
  Portainer has no such setting and also accepts TLS 1.2.
- **Renew:** run the script again before `rpi_server.crt` expires, then redeploy all five containers. They keep
  the old certificate until then. Nothing warns about the expiry date; the script prints it.
- **Address changed:** update `dietpi_host`, run the script again and redeploy. The address is also set in
  `static_ipv4_address` (`roles/network/vars/main.yml`) and in the postgres, mariadb and mongodb compose files.
- **Replace the CA:** `./certs/create_tls_certs.sh --new-ca`, redeploy, then import the new `rpi_ca.crt`.
- Do not stop Pi-hole before deploying it: a stopped container is treated as a first install, and the live
  `pihole.toml` is overwritten. To free port 443, stop only Finances.
- Every deploy deletes the container's `certs` directory on the Pi and uploads the local files again.
  It stops if they are missing, and never creates them.
- **Use it outside this project:** copy `create_tls_certs.sh` anywhere, edit the variables at the top and run it.
  Files are created next to the script. When `../group_vars/all/certs.yml` exists, its values are used instead.
- The certificate files are git-ignored. `rpi_ca.key` is never uploaded; keep a private backup of
  `rpi_ca.key` and `rpi_ca.crt`.

---

## Role Structure

Compose-based container roles share one deploy/upgrade flow in `ansible/common/compose_stack.yml`.
Each role imports it and passes the parameters below as `vars:` on the import itself.
They must not live in `vars/main.yml`: Ansible loads every role's `vars/main.yml` at play
start regardless of tags, and those values stay in scope for the rest of the play, so a
parameter that only one role defines silently applies to every other role too.

```
ansible/
├── certs/create_tls_certs.sh  # creates the shared TLS certificate
├── common/
│   ├── compose_stack.yml      # shared deploy/upgrade flow
│   └── tls_certs.yml          # checks and uploads the shared TLS certificate
├── group_vars/all/            # global vars, split by topic
│   ├── certs.yml              # TLS certificate settings
│   ├── connection.yml         # dietpi_host (IP address), ssh_port
│   ├── containers.yml         # containers_remote_directory, containers_clean_on_deploy
│   ├── dns.yml                # dnsproxy_port
│   ├── system.yml             # auto_reboot, firewall_enable
│   └── users.yml              # new_users, remove_dietpi_user
└── roles/<name>/
    ├── files/                 # compose file, .env, scripts -> /opt/containers/<name>/
    ├── tasks/main.yml         # role hooks + import of the shared flow, carrying the parameters below
    └── vars/main.yml          # project_name and role-internal values only
```

Flow: ensure directory → copy `files/` → make scripts executable → check running →
optional pre-pull → start fresh (seeding a config first when asked) → run the stack's
update script → show output → add UFW rules.

| Parameter | Required | Purpose |
|-----------|----------|---------|
| `project_name` | yes | Stack directory and container name; set in `vars/main.yml`, since role hooks outside the import need it |
| `firewall_stack_ports` | no | List of `{env_key, comment}`; the port is read from `.env`. Omit or `[]` for no firewall rules |
| `update_script_args` | no | Arguments passed to the stack's update script, e.g. `--yes` |
| `pre_pull_image` | no | Pull the image with retries before the first start |
| `seed_config` | no | `{src, dest}` copied into the container before its first start |

Roles that add hooks around the import:

| Role | Hooks |
|------|-------|
| dnsproxy | before: check that `files/.env` and `dnsproxy_port` agree. After: verify loopback resolution |
| homeassistant | before: TLS certificate. After: read `HA_PORT`, wait for the port to answer, set the HTTPS settings and local URL, cron |
| pihole | before: `pihole.toml` and `.env` prep, clean-on-deploy, TLS certificate. After: health wait, sqlite3, blocklists, database prune, cron, live `pihole-FTL` config, own UFW rules including UDP 53 |
| netdata, portainer | before: TLS certificate |
| kafka, mariadb, mongodb, postgres | none, parameters only |

`discordbot` and `finances` stay self-contained: they are git-cloned projects deployed through
their own `utilities/` scripts rather than a compose file in `files/`.

---

## Configuration

Edit `group_vars/all/*.yml` to configure:

### Container Selection

Containers are selected via `--tags` at playbook runtime. No variable to maintain.

```bash
# Deploy a specific container
ansible-playbook -i inventory.yml playbook.yml --tags postgres

# Deploy multiple containers in one run
ansible-playbook -i inventory.yml playbook.yml --tags postgres,pihole,finances,discordbot

# Deploy everything (full playbook, no tags)
ansible-playbook -i inventory.yml playbook.yml
```

### Clean Deploy (Wipe Container Data)

Control which containers to clean on deployment:

```yaml
# Don't clean any containers (default)
containers_clean_on_deploy: []

# Clean only Pi-hole
containers_clean_on_deploy:
  - pihole

# Clean multiple containers
containers_clean_on_deploy:
  - pihole
  - portainer
```

**What gets cleaned:**
- Container stopped and removed (`docker compose down -v`)
- All volumes deleted
- All networks deleted
- Container directory removed from `/opt/containers/`

**Use cases:**
- Pi-hole database corruption or too large
- Fresh start for specific container
- Testing clean deployment

**Command line override:**
```bash
# Override from command line (clean only pihole)
ansible-playbook -i inventory.yml playbook.yml --tags pihole -e 'containers_clean_on_deploy=["pihole"]'
```

### Other Settings
- Network configuration (static IPv4/IPv6, host DNS)
- Host DNS (`dns_servers_plain` in `roles/network/vars/main.yml`)
- DoH upstreams (`roles/dnsproxy/files/.env`)
- User accounts and SSH keys
- SSH port and security settings
- Firewall rules
- Pi-hole database retention
- Auto-reboot behavior


## Update Raspberry Pi Bootloader

Once inside the Raspberry Pi, run the following script to update the bootloader configuration
to enable PCIe support and other settings:

```bash
#!/usr/bin/env bash
cat > /tmp/boot.conf << 'EOF'
[all]
PCIE_PROBE=1
BOOT_UART=1
POWER_OFF_ON_HALT=0
BOOT_ORDER=0xf416
EOF
sudo rpi-eeprom-config --apply /tmp/boot.conf
sudo rpi-eeprom-update -a
vcgencmd bootloader_config
rm -f /tmp/boot.conf
```

---

## Troubleshooting

### SSH Connection Issues
- Ensure SSH keys are properly configured in `group_vars/all/users.yml`
- Use `-k` flag to prompt for password: `ansible-playbook -i inventory.yml playbook.yml -k`
- Check `dietpi_host` in `group_vars/all/connection.yml` has the Pi's IP address
- Ansible matches `~/.ssh/config` entries by that IP, so a `Host rpi` alias does not apply. User and key come from
  `inventory.yml` and `group_vars/all/users.yml`

### Pi-hole Slow Startup
- Run database cleanup: `--tags pihole_cleanup`
- Check database size: `docker exec pihole sqlite3 /etc/pihole/pihole-FTL.db "SELECT COUNT(*) FROM queries;"`
- Verify `maxDBdays: 30` in `pihole.toml`

### Container Deployment Issues
- Verify Docker is running: `docker ps`
- Check container logs: `docker logs <container_name>`

### Firewall Lockout
- Ensure SSH port is allowed before enabling firewall
- Use serial console if locked out
- Firewall role runs LAST to prevent lockouts

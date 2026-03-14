# Fly.io Platform

researched: 2026-03-13
status: complete
tags: infrastructure, deployment, paas, fly.io, flyctl, containers, edge-computing

## Executive Summary

Fly.io is a platform-as-a-service that runs applications in Firecracker micro-VMs close to users worldwide across 30+ regions. Unlike traditional PaaS offerings that abstract away the server, Fly.io gives developers full Linux VM semantics (persistent volumes, SSH access, private networking) while handling orchestration, TLS, load balancing, and global distribution. It occupies a sweet spot between the simplicity of Heroku-style platforms and the power of running your own infrastructure.

## Background

### What Fly.io Is

Fly.io transforms Docker containers into Firecracker micro-VMs and runs them on bare-metal servers in data centers worldwide. Founded by Kurt Mackey, the platform launched around 2020 and has grown significantly in the developer community, particularly among Rails, Elixir, and full-stack web developers.

The core insight: most PaaS platforms run your app in one or two regions. Fly.io runs your app close to your users by deploying it to multiple regions simultaneously, with an Anycast IP that routes requests to the nearest healthy instance.

### Architecture

- **Firecracker micro-VMs**: The same virtualization technology Amazon built for AWS Lambda and Fargate. Each app instance runs in its own lightweight VM with hardware-level isolation, not just container namespaces. VMs boot in roughly 300ms-1s.
- **Anycast networking**: Every Fly.io app gets an Anycast IPv4 and IPv6 address. DNS resolves to the same IP globally, but network routing sends traffic to the nearest Fly.io edge.
- **Fly Proxy**: A custom proxy layer sits in front of all Machines. It handles TLS termination, HTTP/2, load balancing, and can auto-start stopped Machines on incoming requests.
- **WireGuard mesh**: All Machines in an organization are connected via a private WireGuard mesh network (using the `*.internal` DNS domain), enabling secure inter-service communication without exposing ports publicly.

## Key Findings

### 1. Fly Machines (Core Compute)

Fly Machines are the fundamental compute primitive. Each Machine is a Firecracker micro-VM running a Docker image.

**Key properties:**
- Machines are individually addressable and controllable
- They can be started, stopped, and restarted independently
- Stopped Machines are not billed for compute (only volume storage)
- Machines can auto-stop when idle and auto-start on incoming requests (scale-to-zero)
- Each Machine runs in exactly one region
- A Machine is defined by its image, size (CPU/RAM), and configuration

**Machines API**: A REST API for full programmatic control over Machines. You can create, update, start, stop, and destroy Machines via HTTP. This makes Fly.io viable as an infrastructure layer for building your own platforms (e.g., running user workloads, preview environments, or CI runners).

**Machine sizes** (as of late 2024/early 2025):
- `shared-cpu-1x`: 1 shared vCPU, 256MB RAM (smallest)
- `shared-cpu-2x`, `shared-cpu-4x`, `shared-cpu-8x`: Shared CPU variants
- `performance-1x` through `performance-16x`: Dedicated vCPUs, 2GB-32GB+ RAM
- GPU Machines: A100 and L40S GPUs available in select regions

**Auto-start / Auto-stop**:
Configured in `fly.toml` under `[[services]]` or `[http_service]`:
```toml
[http_service]
  auto_stop_machines = "stop"    # or "suspend" or "off"
  auto_start_machines = true
  min_machines_running = 0       # scale to zero
```

### 2. Volumes

Fly Volumes are persistent NVMe-backed storage attached to Machines. They are essentially local SSDs on the host hardware.

**Key characteristics:**
- Volumes are pinned to a specific host/region -- a Machine with a volume can only run on that host
- Volumes persist across Machine restarts and redeployments
- Size: 1GB to 500GB
- Snapshots are taken automatically (daily) and can be used for recovery
- Volumes are NOT replicated -- if the host fails, data can be lost (snapshots provide some protection)
- You can extend a volume's size but not shrink it
- Each volume can only be attached to one Machine at a time

**Commands:**
```bash
flyctl volumes create my_data --region ord --size 10   # 10GB in Chicago
flyctl volumes list
flyctl volumes extend <vol_id> --size 20               # Extend to 20GB
flyctl volumes snapshots list <vol_id>
```

**Best practice**: For data you cannot lose, use a managed database (Fly Postgres, or an external service like Supabase, PlanetScale, Neon). Volumes are best for caches, scratch data, or database files where you manage your own replication.

### 3. Fly Postgres

Fly Postgres is NOT a managed database service in the traditional sense. It is a Fly app running PostgreSQL in Machines with volumes, managed via `flyctl`.

**What it provides:**
- Automated provisioning of a Postgres cluster (leader + optional replicas)
- Automatic failover using `repmgr` or `stolon` (depending on version)
- Connection string management
- Accessible over the private WireGuard network (`.internal` DNS)
- Daily volume snapshots

**What it does NOT provide:**
- SLA-backed uptime guarantees
- Point-in-time recovery (unless you configure WAL archiving yourself)
- Managed backups beyond volume snapshots
- A managed dashboard or query explorer

**Commands:**
```bash
flyctl postgres create                          # Interactive cluster setup
flyctl postgres connect -a my-db-app            # psql shell
flyctl postgres attach my-db-app -a my-web-app  # Set DATABASE_URL secret
flyctl postgres users list -a my-db-app
```

**Alternative**: For production workloads needing managed Postgres, consider Supabase, Neon, or Crunchy Data, then connect from Fly over the public internet or via Fly's private networking to a cloud-VPC.

### 4. Private Networking

All Machines within a Fly organization share a private WireGuard-based network.

- **`.internal` DNS**: Each app is reachable at `<app-name>.internal` over IPv6 within the mesh
- **`fly-replay` header**: The proxy can replay requests to a specific region, useful for directing writes to a primary database region
- **Flycast**: Private load balancing within the org network (allocate a private Flycast IP to expose services only internally)
- **WireGuard tunnels**: You can create a WireGuard peer from your local machine to access `.internal` services directly during development

```bash
flyctl wireguard create    # Create a WireGuard config for local access
flyctl proxy 5432:5432 -a my-db-app   # Proxy a port locally
```

### 5. Secrets

Fly.io stores secrets as encrypted environment variables injected into Machines at boot.

```bash
flyctl secrets set DATABASE_URL="postgres://..." SECRET_KEY="abc123"
flyctl secrets list
flyctl secrets unset SECRET_KEY
```

Setting or unsetting secrets triggers a redeployment of all Machines in the app.

### 6. Autoscaling & Scaling

Fly.io offers several scaling mechanisms:

**Horizontal scaling** (more Machines):
```bash
flyctl scale count 3                    # 3 Machines total
flyctl scale count 3 --region ord,ewr   # Distribute across regions
flyctl scale count web=3 worker=2       # Scale process groups independently
```

**Vertical scaling** (bigger Machines):
```bash
flyctl scale vm shared-cpu-2x
flyctl scale memory 1024                # 1GB RAM
```

**Auto-scaling**:
- Auto-stop/auto-start provides basic scale-to-zero
- `min_machines_running` and `max_machines_running` in `fly.toml` control bounds
- Fly does not currently offer sophisticated auto-scaling based on CPU/request metrics out of the box (as of early 2025); you manage concurrency/scaling more manually or via the Machines API

### 7. The `fly.toml` Configuration File

The `fly.toml` file is the central configuration for a Fly app. Key sections:

```toml
app = "my-app-name"
primary_region = "ord"

[build]
  dockerfile = "Dockerfile"
  # OR
  # builder = "paketobuildpacks/builder:base"

[env]
  PORT = "8080"
  NODE_ENV = "production"

[http_service]
  internal_port = 8080
  force_https = true
  auto_stop_machines = "stop"
  auto_start_machines = true
  min_machines_running = 0

[[vm]]
  size = "shared-cpu-1x"
  memory = "512mb"

[mounts]
  source = "my_data"
  destination = "/data"

[checks]
  [checks.health]
    type = "http"
    port = 8080
    path = "/health"
    interval = "10s"
    timeout = "2s"

[processes]
  web = "node server.js"
  worker = "node worker.js"
```

---

## The `flyctl` CLI

### Installation

```bash
# macOS (Homebrew)
brew install flyctl

# Linux / WSL
curl -L https://fly.io/install.sh | sh

# Windows (PowerShell)
powershell -Command "iwr https://fly.io/install.ps1 -useb | iex"
```

After installation, authenticate:
```bash
flyctl auth login       # Opens browser for OAuth
flyctl auth token       # Display current auth token
```

### Essential Commands Reference

**App lifecycle:**
```bash
flyctl launch              # Create new app (interactive: picks region, sets up Dockerfile, fly.toml)
flyctl deploy              # Build & deploy current directory
flyctl deploy --image <img> # Deploy a pre-built image
flyctl apps list           # List all apps in the org
flyctl apps destroy <name> # Delete an app and all its Machines
flyctl status              # App status: Machines, health checks, regions
flyctl info                # App metadata and IP addresses
```

**Deployment:**
```bash
flyctl deploy                        # Standard deploy (builds + deploys)
flyctl deploy --strategy rolling     # Rolling deploy (default for multi-Machine)
flyctl deploy --strategy bluegreen   # Blue-green deploy
flyctl deploy --strategy canary      # Canary deploy
flyctl deploy --strategy immediate   # Replace all at once
flyctl deploy --wait-timeout 300     # Wait up to 5 min for health checks
```

**Scaling:**
```bash
flyctl scale show                    # Current scale settings
flyctl scale count 3                 # Set number of Machines
flyctl scale vm shared-cpu-2x       # Change VM size
flyctl scale memory 1024            # Set RAM in MB
```

**Secrets:**
```bash
flyctl secrets set KEY=value KEY2=value2
flyctl secrets list
flyctl secrets unset KEY
```

**Logs & debugging:**
```bash
flyctl logs                          # Stream live logs
flyctl logs --region ord             # Logs from a specific region
flyctl ssh console                   # SSH into a running Machine
flyctl ssh console -s                # Select which Machine to SSH into
flyctl ssh console -C "ls /app"      # Run a single command
flyctl doctor                        # Diagnose connectivity issues
flyctl ping <app>.internal           # Ping internal DNS
```

**Machines (lower-level control):**
```bash
flyctl machine list
flyctl machine status <id>
flyctl machine start <id>
flyctl machine stop <id>
flyctl machine destroy <id>
flyctl machine run <image> --region ord   # Run a one-off Machine
```

**Networking:**
```bash
flyctl ips list                      # List allocated IPs
flyctl ips allocate-v4               # Allocate a dedicated IPv4 ($2/mo)
flyctl ips allocate-v6               # Allocate IPv6 (free)
flyctl proxy 5432:5432 -a db-app    # Local port forwarding
flyctl wireguard create              # Create WireGuard tunnel config
```

**Certificates:**
```bash
flyctl certs add example.com         # Add custom domain + auto-TLS
flyctl certs list
flyctl certs show example.com
```

**Postgres-specific:**
```bash
flyctl postgres create
flyctl postgres connect -a <pg-app>
flyctl postgres attach <pg-app>
flyctl postgres detach <pg-app>
flyctl postgres db list -a <pg-app>
```

### Common Workflows

**New project setup:**
```bash
cd my-project
flyctl launch                        # Creates fly.toml, detects framework
# Review fly.toml, adjust settings
flyctl deploy                        # First deploy
flyctl certs add mydomain.com       # Custom domain
```

**Deploying updates:**
```bash
flyctl deploy                        # Builds from Dockerfile, deploys
flyctl status                        # Verify health
flyctl logs                          # Check for errors
```

**Debugging a production issue:**
```bash
flyctl logs                          # Check recent logs
flyctl status                        # Check Machine health
flyctl ssh console                   # SSH in for investigation
flyctl machine restart <id>          # Restart a specific Machine
```

---

## Deployment Models

### 1. Dockerfile (Default & Recommended)

Fly.io builds your Docker image remotely using their build infrastructure and deploys it. This is the most flexible option.

```toml
[build]
  dockerfile = "Dockerfile"
```

The remote builder runs on Fly infrastructure, so you don't need Docker installed locally (though local builds are also supported with `flyctl deploy --local-only`).

### 2. Pre-built Images

Deploy any image from a registry:

```bash
flyctl deploy --image ghcr.io/my-org/my-app:latest
```

### 3. Buildpacks (Paketo/Cloud Native Buildpacks)

Auto-detect language and build without a Dockerfile:

```toml
[build]
  builder = "paketobuildpacks/builder:base"
```

### 4. Framework Launchers

`flyctl launch` detects common frameworks and generates appropriate Dockerfiles and `fly.toml` configs:

- **Rails**: Generates Dockerfile with asset compilation, database migrations, nginx
- **Django**: Python with gunicorn
- **Phoenix/Elixir**: Multi-stage build with releases
- **Next.js**: Standalone output mode
- **Remix**: With built-in Fly adapter
- **Laravel**: PHP with nginx
- **Go, Rust, etc.**: Standard multi-stage builds

The generated Dockerfiles are fully customizable -- they're just starting points.

---

## Pricing & Resource Model

*Note: Pricing is subject to change. Verify at fly.io/pricing for current rates.*

### Free Allowances (per organization)

Fly.io offers a free tier (requires a credit card on file):

- **3 shared-cpu-1x VMs** with 256MB RAM each (running 24/7)
- **3GB persistent volume storage** total
- **160GB outbound data transfer** per month
- Shared IPv4 (via Anycast, free) -- dedicated IPv4 costs $2/month
- Unlimited IPv6
- Automatic TLS certificates

### Compute Pricing (beyond free tier)

**Shared CPU:**
| Size | vCPUs | Base RAM | Price/mo (approx) |
|------|-------|----------|--------------------|
| shared-cpu-1x | 1 shared | 256MB | ~$3.19 |
| shared-cpu-2x | 2 shared | 512MB | ~$6.38 |
| shared-cpu-4x | 4 shared | 1GB | ~$12.76 |
| shared-cpu-8x | 8 shared | 2GB | ~$25.52 |

**Performance (dedicated) CPU:**
| Size | vCPUs | Base RAM | Price/mo (approx) |
|------|-------|----------|--------------------|
| performance-1x | 1 | 2GB | ~$31 |
| performance-2x | 2 | 4GB | ~$62 |
| performance-4x | 4 | 8GB | ~$124 |
| performance-8x | 8 | 16GB | ~$248 |

Additional RAM: ~$5/GB/month

**Stopped Machines are free** -- you only pay for compute while a Machine is running. This makes scale-to-zero genuinely cost-effective.

### Storage Pricing

- **Volumes**: ~$0.15/GB/month (NVMe SSD)
- **Volume snapshots**: Included (daily automatic snapshots)

### Network Pricing

- **Outbound data**: ~$0.02/GB after the 160GB free allowance
- **Inbound data**: Free
- **Dedicated IPv4**: $2/month per IP
- **IPv6**: Free
- **Anycast shared IPv4**: Free

### Fly Postgres Pricing

No additional markup -- you pay for the Machines and Volumes that the Postgres cluster uses. A minimal Postgres setup (1 Machine + 10GB volume) costs roughly $5-7/month.

### GPU Pricing

GPU Machines are billed per-second while running:
- **A100 40GB**: ~$2.50/hr
- **A100 80GB**: ~$3.50/hr
- **L40S**: ~$1.25/hr (approximate, varies)

---

## Strengths & Weaknesses

### Strengths

1. **True edge deployment**: Apps run in 30+ regions worldwide with Anycast routing. Latency improvements are real and significant for global audiences.
2. **Scale to zero**: Stopped Machines cost nothing. Ideal for side projects, staging environments, and low-traffic apps.
3. **Full VM semantics**: SSH access, persistent volumes, custom networking -- you're not trapped in a sandbox. You can run any Linux workload.
4. **Machines API**: Programmable infrastructure for building platforms on top of Fly.io. No other PaaS offers this level of control at this simplicity.
5. **Private networking**: WireGuard mesh between all Machines is elegant and secure. No VPC configuration needed.
6. **Deployment flexibility**: Dockerfiles, buildpacks, pre-built images. No vendor-specific build system lock-in.
7. **Fast deploys**: Firecracker VMs boot quickly. Deployments typically complete in 30-90 seconds.
8. **Process groups**: Run web servers and background workers from the same codebase with different process commands.
9. **Generous free tier**: 3 small VMs free is enough for hobby projects and experiments.

### Weaknesses

1. **Volumes are single-host**: If a host goes down, your volume is unavailable until it recovers. No built-in replication. This makes stateful workloads risky without external backup.
2. **Postgres is semi-managed**: Fly Postgres lacks the operational maturity of RDS, Cloud SQL, or Supabase. Failover can be rough. No managed backups, no PITR out of the box.
3. **Limited autoscaling**: No request-rate or CPU-based autoscaling built in. You set counts and bounds manually.
4. **Remote builder quirks**: The remote Docker builder can be slow or fail under load. Local builds require Docker installed.
5. **Regional limitations**: Not all regions have all Machine sizes or GPUs. Volume availability can be constrained.
6. **Complexity for simple apps**: For a straightforward web app that doesn't need global distribution, the mental model (Machines, volumes, regions, process groups) is heavier than platforms like Railway or Render.
7. **Debugging can be opaque**: When deployments fail or health checks don't pass, error messages are not always clear. `flyctl doctor` helps but doesn't cover everything.
8. **Networking learning curve**: Understanding `.internal` DNS, Flycast, fly-replay headers, and WireGuard tunnels takes time.

---

## Fly.io vs. Alternatives

### vs. Railway

| Aspect | Fly.io | Railway |
|--------|--------|---------|
| Deployment model | Firecracker VMs | Containers |
| Regions | 30+ | Fewer (~5-10) |
| Scale to zero | Yes (native) | Yes |
| Managed Postgres | Semi-managed | Fully managed |
| Pricing model | Per-resource | Usage-based |
| CLI power | Very strong | Good |
| Simplicity | Moderate | Simpler |
| Best for | Global apps, infra-savvy devs | Quick deploys, small teams |

**Choose Railway** for simplicity, managed databases, and when you don't need global distribution. **Choose Fly.io** when you need edge deployment, VM-level control, or the Machines API.

### vs. Render

| Aspect | Fly.io | Render |
|--------|--------|--------|
| Infrastructure | Firecracker VMs | Containers/VMs |
| Global distribution | Native multi-region | Limited regions |
| Free tier | 3 VMs | Free web services (spin down) |
| Managed databases | Semi-managed Postgres | Fully managed Postgres |
| Background workers | Process groups | Separate services |
| Cron jobs | Via Machines API | Built-in |
| Best for | Global, stateful apps | Heroku replacement |

**Choose Render** for a Heroku-like experience with managed databases and simplicity. **Choose Fly.io** for multi-region deployment and infrastructure flexibility.

### vs. Cloudflare Workers

| Aspect | Fly.io | Cloudflare Workers |
|--------|--------|-------------------|
| Runtime | Full Linux VM | V8 isolates |
| Language support | Anything (Docker) | JS/TS/Wasm |
| Cold start | ~300ms-1s | <1ms |
| Persistent storage | Volumes, Postgres | KV, R2, D1, Durable Objects |
| Execution limit | Unlimited | 30s (free), 15min (paid) |
| Use case | Full applications | Edge functions, APIs |
| WebSockets | Yes | Yes |

**Choose Cloudflare Workers** for lightweight edge functions, API proxies, and static site augmentation. **Choose Fly.io** for full applications that need a real server, persistent connections, background processing, or arbitrary Linux workloads.

### vs. AWS ECS/Fargate

| Aspect | Fly.io | AWS ECS/Fargate |
|--------|--------|-----------------|
| Complexity | Low-moderate | High |
| Multi-region | Built-in | Manual (per-region setup) |
| Networking | Automatic WireGuard | VPC configuration |
| Pricing | Simple, per-resource | Complex, many dimensions |
| Ecosystem | Focused | Massive (all of AWS) |
| Best for | Small-medium teams | Enterprise, complex architectures |

**Choose Fly.io** when you want multi-region without DevOps overhead. **Choose AWS** when you need the full cloud ecosystem, compliance certifications, or enterprise support contracts.

---

## Practical Implications

### When to Use Fly.io

**Ideal use cases:**
- Web applications serving a global audience (latency matters)
- Side projects and experiments (scale-to-zero keeps costs at $0)
- Full-stack apps with web + worker processes
- Applications needing SSH access or custom system-level tooling
- Building platforms that spawn user workloads (via Machines API)
- Elixir/Phoenix and Rails apps (first-class community support)
- Preview/staging environments that spin down when unused

**Poor fit:**
- Applications needing a fully managed, enterprise-grade database
- Teams wanting zero infrastructure knowledge requirements
- Workloads needing auto-scaling based on metrics
- Apps with strict data residency requirements (limited region selection vs. hyperscalers)
- Large-scale data processing or ML training (limited GPU availability)

### Quick Start Recipe

For a typical web application deployment:

```bash
# 1. Install flyctl
brew install flyctl

# 2. Authenticate
flyctl auth login

# 3. Initialize in your project directory
cd my-project
flyctl launch
# Follow prompts: pick app name, region, review generated Dockerfile + fly.toml

# 4. Set secrets
flyctl secrets set DATABASE_URL="postgres://..." SECRET_KEY_BASE="..."

# 5. Deploy
flyctl deploy

# 6. Verify
flyctl status
flyctl open    # Opens the app in your browser

# 7. Custom domain
flyctl certs add myapp.com
# Point DNS A record to the app's IPv4, AAAA to IPv6
```

### Tips from Practice

- **Always set `min_machines_running = 1`** for production apps to avoid cold-start latency on the first request after idle
- **Use `flyctl proxy`** to access internal services (databases) from your local machine during development
- **Multi-process apps**: Use `[processes]` in `fly.toml` to run web and worker from the same image, scaled independently
- **Health checks matter**: Configure proper health checks so deploys don't succeed with broken code. The default checks are often too permissive
- **Watch your regions**: Deploying to many regions multiplies your Machine count and cost. Start with 1-2 regions and expand as needed
- **Volume backups**: For any data you care about, set up external backups. Don't rely solely on volume snapshots

---

## Sources & Further Reading

- **Official docs**: https://fly.io/docs/ -- comprehensive and well-maintained
- **Fly.io blog**: https://fly.io/blog/ -- architectural deep dives and feature announcements
- **Community forum**: https://community.fly.io/ -- active community, good for troubleshooting
- **flyctl source**: https://github.com/superfly/flyctl -- open source CLI
- **Machines API reference**: https://fly.io/docs/machines/api/ -- REST API for programmatic control
- **Pricing page**: https://fly.io/pricing/ -- always verify current pricing here
- **Fly.io status**: https://status.flyio.net/ -- uptime and incident history

## Open Questions

- **Autoscaling roadmap**: Fly.io has hinted at more sophisticated autoscaling. Current state should be verified -- they may have shipped metric-based scaling by now.
- **LiteFS status**: Fly.io developed LiteFS for distributed SQLite. Its current maintenance status and production readiness should be verified for any SQLite-based architecture decisions.
- **GPU availability**: GPU Machine availability varies by region and is sometimes capacity-constrained. Check current availability if GPU workloads are planned.
- **Fly Kubernetes (FKS)**: Fly.io announced a Kubernetes compatibility layer. Its maturity and feature completeness should be evaluated if Kubernetes compatibility is a requirement.
- **Pricing changes**: Fly.io has adjusted pricing multiple times. All dollar amounts in this document should be verified against the current pricing page before making financial decisions.

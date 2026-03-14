# Sprites (sprites.dev) -- Stateful Sandbox Environments

researched: 2026-03-13
status: complete
tags: infrastructure, cloud, sandboxes, ai-agents, microvm, fly-io, containers, sovereign

## Executive Summary

Sprites is a product by Fly.io that provides persistent, hardware-isolated Linux environments (microVMs) for running arbitrary code. Each "Sprite" is a stateful sandbox with a persistent ext4 filesystem, checkpoint/restore capability, automatic dormancy (no billing when idle), and a unique URL for HTTP access. The product is purpose-built for AI agent workloads, untrusted code execution, and persistent development environments. It offers CLI, REST API, JavaScript SDK, and Go SDK access. Authentication is through Fly.io accounts, and new users receive $30 in trial credits.

## Background

Sprites is built on Fly.io's infrastructure, leveraging their expertise in running microVMs (likely Firecracker-based, given Fly.io's established use of that technology). The product addresses the gap between ephemeral serverless functions (which lose state between invocations) and full VMs (which are expensive to keep running). Sprites occupies a middle ground: a small, persistent Linux computer that boots fast, keeps its filesystem between runs, and stops billing when idle.

The product uses Fly.io's OAuth for authentication (`api.fly.io/oauth/authorize`), meaning users sign up via Fly.io accounts. The documentation is hosted at `docs.sprites.dev` and the source is public on GitHub (`superfly/sprites-docs`).

## Key Findings

### What a Sprite Is

A Sprite is a hardware-isolated execution environment -- essentially a lightweight microVM running Linux with:

- A full, mutable ext4 filesystem that persists between runs
- NVMe storage during execution, backed up to durable object storage when idle
- The ability to install any tools, packages, or software
- A unique URL for HTTP access to services running inside
- Root access to a full Linux environment

The tagline is "Stateful sandbox environments with checkpoint & restore."

### Comparison to Serverless Functions

| Feature | Serverless Functions | Sprites |
|---------|----------------------|---------|
| **State** | Ephemeral | Persistent |
| **Filesystem** | Read-only or temporary | Full ext4, persists between runs |
| **Startup** | Cold starts (100ms to seconds) | Instant -- wake from hibernation |
| **Billing** | Per-invocation | Per-second, free when idle |
| **Environment** | Fixed container image | Full Linux, install anything |
| **Isolation** | Container-level | Hardware-level (dedicated microVM) |

### CLI Tool

Installation is straightforward:

```bash
curl https://sprites.dev/install.sh | bash
```

Available for macOS, Linux, and Windows. Core CLI workflow:

```bash
sprite login                        # Authenticate via Fly.io
sprite create my-sprite             # Create a new sprite
sprite exec -s my-sprite ls -la     # Run a command
sprite console -s my-sprite         # Interactive console session
```

### REST API

The API is at `api.sprites.dev` with bearer token authentication:

```bash
# Create a sprite
curl -X PUT https://api.sprites.dev/v1/sprites/my-sprite \
  -H "Authorization: Bearer $SPRITES_TOKEN"

# Execute a command
curl -X POST https://api.sprites.dev/v1/sprites/my-sprite/exec \
  -H "Authorization: Bearer $SPRITES_TOKEN" \
  -d '{"command": "echo hello"}'
```

### SDK Support

**JavaScript** (`@fly/sprites`):
```javascript
import { SpritesClient } from '@fly/sprites';
const client = new SpritesClient(process.env.SPRITES_TOKEN);
const sprite = client.sprite('my-sprite');
const { stdout } = await sprite.exec('echo hello');
```

**Go**:
```go
client := sprites.New("your-auth-token")
sprite := client.Sprite("my-sprite")
cmd := sprite.Command("echo", "hello", "world")
output, err := cmd.Output()
```

### Checkpoint & Restore

Sprites support unlimited checkpoints. The workflow is:

1. Make changes to the environment (install packages, write files, build databases)
2. Checkpoint when satisfied -- saves the full state
3. Restore to any previous checkpoint if needed

This is analogous to Docker image layers or VM snapshots, but integrated into the runtime lifecycle rather than being a build-time artifact.

### Dormancy and Idle Behavior

Sprites have a two-tier idle system:

- **Warm**: Sprite goes warm immediately when idle. Resume is fast. No compute charges.
- **Cold**: After extended inactivity, Sprite goes cold. Resume takes longer (filesystem must be restored from object storage). No charges.

In both states, the full filesystem is preserved. Billing stops when the Sprite is idle. The Sprite automatically wakes on the next API call or HTTP request to its unique URL.

### Persistence Model

- During execution: data on fast NVMe storage
- When idle: automatically backed up to durable object storage
- On wake: automatically restored from storage
- Filesystem type: standard ext4
- State: fully mutable, persistent between runs

### Security / Isolation Model

- **Hardware-level isolation**: Each Sprite runs in a dedicated microVM (not a shared container)
- This is almost certainly Firecracker-based, given Fly.io's infrastructure
- Firecracker provides KVM-based virtualization with a minimal device model, offering near-bare-metal isolation
- Each Sprite is isolated from other Sprites and from the host system
- This is meaningfully stronger than container-level isolation (Docker, etc.)

### Unique URLs

Every Sprite gets a unique URL for HTTP access. This allows services running inside a Sprite to be reached without additional networking configuration. The URL pattern appears to follow `{sprite-name}.sprites.dev` or similar, though the exact format was not explicitly documented in the pages reviewed.

### Pricing

- **$30 trial credits** for new accounts (described as "enough to create ~500 Sprites")
- **Per-second billing** for compute
- **No charges when idle** (warm or cold)
- Exact per-second rates were not visible on the homepage or docs overview. A dedicated pricing page does not appear to exist at `/pricing` (returns 404).
- Given the $30 / ~500 Sprites ratio, each Sprite creation/session costs roughly $0.06 on average, though actual costs depend on runtime duration and resource usage.

### Use Cases (Per Official Docs)

1. **AI Code Execution** -- running LLM-generated code (Claude Code explicitly mentioned) in isolated environments
2. **Untrusted Code** -- safely executing user-submitted code
3. **Development Environments** -- persistent dev environments that maintain state between sessions
4. **Long-lived Services** -- services that go idle automatically and resume on request
5. **CI/CD Tasks** -- testing code against live git repos with full environment access

## Practical Implications for Sovereign

Sprites appears to be a strong fit for the Sovereign project's multi-agent orchestration requirements. Key alignment points:

### Advantages

1. **Purpose-built for AI agents**: Sprites explicitly targets this use case and mentions Claude Code by name. The product is designed for exactly this workload.

2. **Programmatic control**: REST API, JavaScript SDK, and Go SDK all support creating and managing Sprites programmatically. An orchestrator can spin up agent environments on demand.

3. **Statefulness**: Each agent's environment persists between interactions. An agent can install tools, clone repos, build projects, and the state survives across sessions. This is critical for long-running agent tasks.

4. **Checkpoint/restore for branching**: The checkpoint system could enable speculative execution -- checkpoint before a risky operation, try it, restore if it fails.

5. **Cost efficiency**: Idle agents cost nothing. In a multi-agent system where agents may be waiting for each other, this is significant.

6. **Security isolation**: Hardware-level isolation means a compromised agent cannot affect other agents or the orchestrator.

7. **Unique URLs**: Each agent could expose an API at its unique URL, enabling inter-agent communication via HTTP without complex networking.

8. **Fly.io backing**: Built on Fly.io's mature infrastructure. Not a startup's first product -- it's an extension of an established platform.

### Concerns

1. **Pricing opacity**: No public pricing page. The $30 trial credit is the only concrete number. For budgeting Sovereign at scale, we need actual per-second rates.

2. **Cold start latency**: Cold Sprites "take a bit longer" to wake. For time-sensitive agent coordination, this could be problematic. Warm resume is described as fast but no exact numbers are given.

3. **Resource limits**: No documentation found on CPU, RAM, or disk limits per Sprite. For agent workloads that need significant compute (e.g., running builds), this matters.

4. **Vendor lock-in**: Tightly coupled to Fly.io. No self-hosted option. If Fly.io deprecates or changes Sprites, migration would require significant work.

5. **Maturity**: Sprites appears to be a relatively new product. The docs are minimal (only a few pages: Overview, Quickstart, Working with Sprites, CLI Reference). This suggests early-stage software.

6. **Network access from Sprites**: It's unclear whether Sprites have outbound internet access (for cloning repos, installing packages from registries, calling APIs). This would be essential for agent workloads.

7. **Concurrency limits**: No documentation on how many Sprites can be created per account or run simultaneously. For Sovereign's multi-agent model, this is critical.

8. **No Docker/OCI image support mentioned**: Sprites appear to start from a base Linux image and require manual setup. There is no mention of starting from a Docker image, which means environment provisioning might need to happen via checkpoints or setup scripts.

## Comparison to Alternatives

| Feature | Sprites | Docker | Fly.io Machines | E2B | Modal |
|---------|---------|--------|-----------------|-----|-------|
| **Isolation** | Hardware (microVM) | Container (cgroups) | Hardware (microVM) | Hardware (microVM) | Container |
| **Persistence** | Built-in, automatic | Volumes (manual) | Volumes (manual) | Session-based | Ephemeral |
| **Checkpoint/Restore** | Native | Experimental (CRIU) | Not available | Not available | Snapshots |
| **Dormancy** | Automatic, free | N/A | Manual stop/start | Session timeout | Auto-scale to zero |
| **Unique URLs** | Built-in | Requires proxy | Built-in | Not standard | Built-in |
| **AI Agent Focus** | Primary use case | General purpose | General purpose | Primary use case | ML workloads |
| **SDK Quality** | JS, Go, REST | Extensive ecosystem | REST, flyctl | Python, JS | Python |
| **Self-hostable** | No | Yes | No | No | No |

**E2B** is the closest competitor -- also microVM-based sandboxes designed for AI code execution. E2B uses custom Docker images as starting points (an advantage) but lacks native checkpoint/restore and automatic dormancy.

**Fly.io Machines** are the underlying technology. Sprites appears to add the statefulness, checkpoint, and dormancy layer on top of Fly Machines.

**Modal** is strong for Python ML workloads with GPU support but less suited to general-purpose agent environments.

**Docker** remains the most flexible option but requires managing your own infrastructure and provides weaker isolation.

## Sources & Further Reading

- Homepage: https://sprites.dev/
- Documentation: https://docs.sprites.dev/
- Docs source (GitHub): https://github.com/superfly/sprites-docs
- API base URL: https://api.sprites.dev/v1/
- API reference: https://sprites.dev/api
- JavaScript SDK: `@fly/sprites` (npm)
- Intro video: https://www.youtube-nocookie.com/embed/7BfTLlwO4hw
- CLI install: `curl https://sprites.dev/install.sh | bash`

## Open Questions

1. **What are the exact per-second compute rates?** No pricing page exists. Need to sign up or contact sales.
2. **What are the CPU/RAM/disk specs per Sprite?** Not documented in available pages.
3. **Can Sprites start from Docker/OCI images?** Not mentioned; appears to use a fixed base Linux image.
4. **What is the cold start latency?** Warm is "fast," cold is "a bit longer" -- no concrete numbers.
5. **Do Sprites have outbound internet access?** Not explicitly documented.
6. **What are the concurrency/account limits?** Not documented.
7. **Is there a way to configure networking between Sprites?** (e.g., private networking for agent clusters)
8. **What Linux distribution/version is the base image?** Not documented.
9. **Is there webhook/event support?** (e.g., notify when a Sprite finishes a task)
10. **What is the data durability guarantee for persisted state?** Object storage is mentioned but no SLA.

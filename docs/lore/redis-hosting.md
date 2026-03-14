# Redis Hosting Options for Agent Orchestration

researched: 2026-03-13
status: complete
tags: redis, infrastructure, sovereign, hosting, pricing, agents, message-bus

## Executive Summary

For the Sovereign project's modest agent coordination workload, **Upstash is the clear winner for getting started** -- its free tier covers 10,000 commands/day, and pay-per-request pricing means near-zero cost at low usage. Running Redis on a Sprite is technically feasible but introduces a dormancy problem that undermines the always-available message bus requirement. For a production-grade system that outgrows Upstash's free tier, a $4-6/month VPS with self-hosted Valkey (the open-source Redis fork) offers the best cost-to-capability ratio.

## Background

Sovereign is a cloud-based multi-agent orchestration system where Redis serves as a shared message bus and state store. Agents coordinate through Redis -- posting status updates, sending messages, and maintaining shared data structures. The expected usage profile is:

- **Low-to-moderate throughput**: Agent coordination messages, not high-frequency data streams
- **Small data sizes**: Status objects, task descriptions, message payloads (not large blobs)
- **Availability matters**: The orchestrator needs to reach Redis on every tick to survey agent state
- **Persistence is nice but not critical**: Most data is ephemeral coordination state, not the source of truth
- **Pub/Sub likely needed**: For real-time agent-to-agent notifications

The infrastructure context includes Sprites (sprites.dev) as the planned runtime for agents, with Fly.io as the underlying platform.

## Key Findings

### 1. Upstash (Serverless Redis)

**Pricing model**: Pay-per-request with a generous free tier.

| Tier | Monthly Cost | Commands | Storage | Bandwidth |
|------|-------------|----------|---------|-----------|
| Free | $0 | 10,000/day | 256 MB | Limited |
| Pay-As-You-Go | $0.2 per 100K commands | Unlimited | 1 GB included | $0.15/GB |
| Pro 2000 | $280/mo | Unlimited | 2 GB | 200 GB |

**Key details**:
- Commands are billed per request: $0.000002 per command ($0.2 per 100K)
- Free tier: 10,000 commands/day across all databases, max 256 MB, single region
- Pay-as-you-go: metered from first command beyond free tier
- Multi-region replication available (adds cost)
- TLS encryption included on all tiers
- REST API available (not just Redis protocol) -- useful for calling from serverless/edge
- Supports Redis data structures, Pub/Sub, Lua scripting, streams

**Suitability for Sovereign**:
- At agent-orchestration scale (say 1,000-5,000 commands/day), the free tier covers it entirely
- Even at 10x that scale, cost would be ~$0.60-3.00/month
- REST API is a bonus -- agents in Sprites can call it via HTTP without a Redis client library
- Global latency is decent but not exceptional (single region on free tier)
- **Limitation**: Pub/Sub on Upstash uses polling under the hood (not true persistent connections), which adds latency. For real-time agent notifications, this could be a 100-200ms delay vs. true Redis Pub/Sub

**Verdict**: Excellent starting point. The free tier alone likely covers the prototyping and early production phases. The per-request model means you only pay for what you use, which is ideal for a system that may be idle for hours between orchestration sessions.

### 2. Running Redis on a Sprite

**The idea**: Since Sprites are persistent microVMs with ext4 filesystems, install Redis inside one and use the Sprite's unique URL as the Redis endpoint.

**How it would work**:
1. Create a Sprite, install Redis (or Valkey), configure it to listen on HTTP or TCP
2. The Sprite's unique URL provides network access
3. Redis data persists on the Sprite's filesystem between runs
4. When idle, the Sprite goes dormant (no billing)

**The dormancy problem**: This is the critical issue. Sprites go dormant when inactive and wake on the next HTTP/API request. But Redis is a TCP service, not an HTTP service. The implications:

- If the orchestrator connects via the Sprite's HTTP URL with a Redis-over-HTTP proxy, the first request would wake the Sprite, but there would be a cold-start delay (potentially seconds for a cold Sprite)
- If using native Redis protocol (TCP), it's unclear whether Sprites support arbitrary TCP port exposure and whether a TCP connection would wake a dormant Sprite
- **Every orchestrator tick would need to handle the possibility that Redis is waking up**, adding latency and error-handling complexity
- If the orchestrator ticks every few seconds, the Sprite may never go dormant (which means continuous billing)
- If the orchestrator ticks infrequently (minutes), cold starts become a real latency issue

**Cost estimate**: If the Sprite stays warm during active orchestration (say 2-4 hours/day), billing would be minimal. Based on Sprites' "$30 for ~500 Sprites" heuristic, sustained usage costs would likely be $5-15/month -- comparable to a small VPS.

**Persistence**: Redis data would survive Sprite dormancy since the filesystem persists. However, Redis writes data to disk asynchronously by default (RDB snapshots every few minutes, or AOF for every write). If the Sprite is forcefully put to sleep mid-operation, you could lose recent writes unless AOF is configured with `appendfsync always`.

**Tradeoffs**:

| Factor | Assessment |
|--------|-----------|
| Cost | Potentially free during idle, $5-15/mo active |
| Setup complexity | Medium -- install Redis, configure networking, handle wake/sleep |
| Reliability | Questionable -- dormancy creates availability gaps |
| Persistence | Good if AOF configured, risky with default RDB |
| Latency | Variable -- fast when warm, slow on cold wake |
| Operational overhead | High -- you manage Redis yourself inside a microVM |

**Verdict**: Clever but problematic. The dormancy model that makes Sprites great for agents (which can tolerate wake-up latency) is a liability for infrastructure services like Redis that need to be always-available. The orchestrator-Redis relationship is fundamentally different from the orchestrator-agent relationship: agents can be woken on demand, but the message bus should be ready when the orchestrator needs it.

**When it might work**: If the orchestrator itself runs on a Sprite and Redis runs in the same Sprite (colocated), they wake and sleep together. This avoids the "Redis is asleep when the orchestrator needs it" problem. But it couples the orchestrator lifecycle to the Redis lifecycle, and you lose the ability to run Redis as a shared service accessible by multiple agents independently.

### 3. Redis Cloud (by Redis Inc.)

**Pricing**:

| Tier | Cost | Storage | Notes |
|------|------|---------|-------|
| Free | $0 | 30 MB | Single DB, best-effort SLA |
| Essentials | From $5/mo | 250 MB - 100 GB | Shared infra, up to 99.99% SLA |
| Pro | From $200/mo | Unlimited | Dedicated, multi-region |

**Key details**:
- Free tier is 30 MB -- tight but potentially enough for coordination state
- Essentials at $5/month gives 250 MB with proper SLA
- Available on AWS, Azure, and GCP
- Full Redis feature set including Pub/Sub, Streams, modules
- Redis Flex option at lower cost (10% RAM, rest on flash)

**Suitability for Sovereign**: The free tier (30 MB) is smaller than Upstash (256 MB) but includes true Redis protocol with real Pub/Sub. The $5/month Essentials tier is competitive. However, Upstash's pay-per-request model is more cost-efficient at low usage since Redis Cloud charges a flat monthly rate regardless of usage.

**Verdict**: Solid option if you outgrow Upstash and want a managed service with true Redis Pub/Sub. The $5/month Essentials tier is reasonable. But for Sovereign's current scale, Upstash's free tier is more generous.

### 4. Other Managed Redis Services

#### AWS ElastiCache / MemoryDB
- **Smallest instance**: cache.t3.micro at ~$12-15/month
- **No free tier** for ElastiCache (free tier exists for MemoryDB Serverless but it's complex)
- **Overkill** for this use case -- designed for production workloads at scale
- Not recommended at this stage

#### Google Cloud Memorystore
- **Smallest instance**: Basic tier, 1 GB, ~$35/month
- **No free tier**
- Expensive for small workloads. Not recommended.

#### Aiven for Redis (now Valkey)
- **Smallest plan**: Hobbyist at ~$0 (limited) or Startup at ~$19/month
- Aiven has migrated to Valkey (the open-source Redis fork)
- Good managed service but pricey at the low end
- Better suited when you need managed Valkey at medium scale

#### Railway
- Redis available as a plugin/service
- Pricing: $5/month base (Hobby plan) + resource usage (~$0.000463/min for compute)
- Roughly $5-10/month for a small Redis instance
- Simple setup, good developer experience
- Decent option if already using Railway for other services

#### Render
- Redis available as a managed service
- Free tier: 25 MB, single instance, eviction after 90 days of inactivity
- Paid: starts at $7/month for 25 MB (Starter), $25/month for 100 MB (Standard)
- Expensive per-MB compared to alternatives

#### Fly.io (Native Redis/Valkey)
- Run Redis/Valkey on a Fly Machine (not a Sprite)
- Shared-cpu-1x with 256 MB: ~$2-3/month
- Persistent volume: $0.15/GB/month
- **Interesting option** since Sovereign is already in the Fly.io ecosystem via Sprites
- Fly Machines can be set to auto-stop/auto-start (similar to Sprites but for services)
- Could configure auto-start on connection, reducing idle costs
- Same network as Sprites -- low latency between Redis and agent Sprites

**This deserves special consideration**: Running Valkey on a Fly Machine keeps everything in the Fly.io ecosystem alongside Sprites, provides low-latency access from agent Sprites on the same network, and costs $2-3/month for a small always-on instance. Fly Machines support auto-stop (scale to zero) with auto-start on TCP connection, which partially solves the dormancy problem -- the machine wakes when the orchestrator connects.

### 5. Self-Hosted on a VPS

Running Redis (or Valkey) on a cheap VPS is straightforward and cost-effective.

**Cost comparison of small VPS providers**:

| Provider | Smallest Plan | RAM | Storage | Monthly Cost |
|----------|--------------|-----|---------|-------------|
| Hetzner Cloud | CX22 | 2 GB | 20 GB | ~$4.50/mo (EUR 3.99) |
| DigitalOcean | Basic | 1 GB | 25 GB | $6/mo |
| Vultr | Cloud Compute | 1 GB | 25 GB | $6/mo |
| Linode (Akamai) | Nanode | 1 GB | 25 GB | $5/mo |
| Oracle Cloud | ARM Free | 24 GB | 200 GB | $0 (always free tier) |

**Setup**: Install Redis/Valkey, configure persistence (AOF recommended), set a password, enable TLS if exposed to internet, set up a firewall. Takes 15-30 minutes.

**Oracle Cloud free tier** deserves a mention: they offer an always-free ARM instance with 24 GB RAM and 200 GB storage. This is absurdly generous for running Redis. The catch: Oracle Cloud's free tier has historically been reliable but there are occasional reports of instances being reclaimed. Not recommended for production-critical infrastructure, but hard to beat at $0.

**Tradeoffs**:

| Factor | Assessment |
|--------|-----------|
| Cost | $0-6/month |
| Setup | 15-30 minutes, well-documented |
| Reliability | Good (you manage it, but Redis is very stable) |
| Persistence | Full control over RDB/AOF configuration |
| Maintenance | Occasional updates, monitoring |
| Networking | Need to handle TLS, firewall, DNS |

**Verdict**: Best bang for buck if you're comfortable with basic sysadmin. A $4.50/month Hetzner instance running Valkey gives you full Redis compatibility, real Pub/Sub, persistence, and more resources than any managed free tier.

### 6. Alternatives to Redis

For agent message passing and state, Redis is a natural choice but not the only one.

#### Valkey
- **What**: Open-source fork of Redis, maintained by Linux Foundation after Redis changed its license
- **Compatibility**: Drop-in Redis replacement, same protocol and commands
- **Status**: Production-ready, backed by AWS, Google, Oracle, and others
- **Recommendation**: Use Valkey instead of Redis for self-hosted deployments. Same thing, truly open-source (BSD license)

#### KeyDB
- **What**: Multi-threaded Redis fork (now owned by Snap Inc.)
- **Advantage**: Better multi-core performance than Redis
- **Relevance**: Overkill for this use case -- the bottleneck isn't Redis CPU

#### DragonflyDB
- **What**: Modern Redis-compatible in-memory store, written in C++
- **Advantage**: Much better memory efficiency and multi-core performance
- **Relevance**: Impressive but overkill. Designed for high-throughput workloads

#### NATS
- **What**: Lightweight, high-performance messaging system
- **Strength**: Purpose-built for message passing, exactly what Sovereign needs for agent coordination
- **Features**: Pub/Sub, request/reply, queue groups, JetStream (persistence)
- **Cost**: Self-hosted only (no managed service at this scale), but very lightweight -- runs on the smallest VPS
- **Consideration**: NATS is arguably a better architectural fit than Redis for pure message passing. Redis's value is that it also serves as a key-value store for agent state. NATS with JetStream can do both but the key-value semantics are less natural

#### SQLite (via Turso/libSQL)
- **What**: Use SQLite as the coordination store
- **Turso**: Managed SQLite-compatible service with a generous free tier (500 databases, 9 GB storage, 25M row reads/month)
- **Strength**: Extremely simple, no server to manage, SQL interface
- **Weakness**: No native Pub/Sub. Would need polling for message notification. Higher latency than Redis for rapid state checks
- **Consideration**: If the orchestrator polls on a fixed tick anyway (not event-driven), the lack of Pub/Sub may not matter. SQLite/Turso could serve as the state store with agents polling for messages

#### PostgreSQL (via Supabase/Neon)
- **What**: Use Postgres as the coordination store with LISTEN/NOTIFY for Pub/Sub
- **Supabase**: Free tier includes Postgres with real-time features
- **Neon**: Serverless Postgres with generous free tier (512 MB storage, auto-scaling)
- **Strength**: LISTEN/NOTIFY provides basic Pub/Sub. Full SQL for complex state queries. Supabase adds real-time subscriptions
- **Weakness**: Higher latency than Redis. More overhead for simple key-value operations
- **Consideration**: If Sovereign's state model becomes more complex (relational data, queries, history), Postgres becomes appealing. It's a Swiss Army knife

## Practical Implications

### Recommended Path for Sovereign

**Phase 1 -- Prototype (now)**: Use **Upstash free tier**. Zero cost, zero setup, accessible from anywhere via REST API or Redis protocol. The 10,000 commands/day limit is ample for prototyping. Upstash is already ready to go.

**Phase 2 -- Early production**: If Pub/Sub latency becomes an issue with Upstash (its polling-based Pub/Sub adds latency), consider one of:
- **Fly.io Machine running Valkey** ($2-3/month) -- stays in the same ecosystem as Sprites, low latency, auto-start on connection
- **Hetzner VPS running Valkey** ($4.50/month) -- more resources, full control

**Phase 3 -- Scale**: If the system grows significantly, Upstash pay-as-you-go or Redis Cloud Essentials ($5/month) provide managed scaling without operational burden.

### Redis-on-a-Sprite: Not Recommended

The dormancy model is wrong for an infrastructure service. Use Sprites for agents (which benefit from dormancy) and a separate always-available service for Redis. If staying in the Fly.io ecosystem, a Fly Machine (not a Sprite) is the right primitive for Redis -- Machines support auto-stop/auto-start on TCP connection, which is a better fit than Sprite dormancy for a database service.

### Consider NATS as an Alternative

If the primary need is message passing between agents (not general key-value storage), NATS is architecturally cleaner. It's purpose-built for this exact pattern and extremely lightweight. The tradeoff is losing Redis's versatile data structures, but for a coordination bus, NATS's messaging primitives (request/reply, queue groups, subjects) may be more natural than Redis Pub/Sub.

### The Fly.io Ecosystem Play

Since Sovereign is already planning to use Sprites (Fly.io) for agent runtime, there's a strong argument for keeping Redis/Valkey on Fly.io as well:
- Same private network -- low latency, no public internet exposure
- Single billing relationship
- Fly Machines are well-suited for small always-on services
- Simplifies networking (no firewall/TLS complexity between agents and Redis)

## Cost Summary Table

| Option | Monthly Cost | Setup Effort | True Pub/Sub | Persistence | Always Available |
|--------|-------------|-------------|-------------|-------------|-----------------|
| Upstash Free | $0 | None | No (polling) | Yes | Yes |
| Upstash PAYG | $0.20/100K cmds | None | No (polling) | Yes | Yes |
| Redis Cloud Free | $0 | Minimal | Yes | Yes | Yes (best-effort) |
| Redis Cloud Essentials | $5/mo | Minimal | Yes | Yes | Yes (99.99%) |
| Fly Machine + Valkey | $2-3/mo | Medium | Yes | Yes | Yes (auto-start) |
| Redis on a Sprite | $0-15/mo | Medium | Yes | Risky | No (dormancy) |
| Hetzner VPS + Valkey | $4.50/mo | Medium | Yes | Yes | Yes |
| Oracle Free + Valkey | $0 | Medium | Yes | Yes | Mostly (reclaim risk) |
| NATS (self-hosted) | $0-6/mo | Medium | Yes (native) | Yes (JetStream) | Yes |
| Turso (SQLite) | $0 | Low | No | Yes | Yes |
| Supabase Postgres | $0 | Low | Partial (LISTEN/NOTIFY) | Yes | Yes |

## Sources & Further Reading

- Upstash Redis documentation: https://upstash.com/docs/redis
- Upstash pricing: https://upstash.com/pricing
- Redis Cloud pricing: https://redis.io/pricing/
- Valkey project: https://valkey.io/
- NATS messaging: https://nats.io/
- Fly.io Machines: https://fly.io/docs/machines/
- Sprites documentation: https://docs.sprites.dev/
- Turso (managed SQLite): https://turso.tech/pricing
- Hetzner Cloud: https://www.hetzner.com/cloud/
- Existing Sprites lore: `lore/sprites.md`

## Open Questions

1. **Fly.io private networking**: Can Sprites access Fly Machines on the same private network without public internet? This would make the "Valkey on a Fly Machine" option even more compelling.
2. **Upstash Pub/Sub latency**: What is the actual observed latency for Upstash's polling-based Pub/Sub? Is it 50ms? 200ms? This determines whether it's acceptable for agent coordination.
3. **Sprites TCP support**: Can Sprites expose arbitrary TCP ports (not just HTTP)? If so, running Redis on a Sprite becomes more viable (though dormancy remains an issue).
4. **NATS on Fly.io**: Has anyone run NATS on a Fly Machine? Synadia (NATS creators) may have documentation on this.
5. **Sovereign's actual access pattern**: Will the orchestrator poll on a fixed tick (making Pub/Sub less important) or react to events (making Pub/Sub essential)? This fundamentally affects which options are viable.

# Sovereign

**Autonomous Cloud Orchestration Through Agent Collaboration**

*An orchestrator that manages services, tasks, agents, and cloud resources by delegating work to ephemeral AI agents — coordinated through Activity Sourcing over Redis.*

---

## Philosophy

Sovereign is Claude Code for the cloud. A single orchestrator heartbeat evaluates the world, decides what needs doing, and spins up purpose-built agents to do it. Agents are ephemeral processes — they live only as long as their task demands, communicate through activity streams, and die when finished. The entire history of the system is a timeline of activities, readable like a feed.

No daemons polling. No complex state machines. Just a tick, a snapshot, a decision, and delegation.

---

## Goals

**V1 ships a system that can iterate on itself.** Deploy Sovereign to a Sprite (sprites.dev), point it at its own repo, and it can receive tasks to improve its own code, deploy new versions of itself, and recover from bad deploys — all visible in the activity feed.

This is the north star for V1. If Sovereign can manage Sovereign, it can manage anything. Every architectural decision flows from this constraint:

- **Stateless ticks** — so a new version can replace the old one mid-flight.
- **Activity Sourcing** — so the new version reconstructs full context from the stream.
- **Ephemeral agents** — so no long-running process needs to survive a redeploy.
- **Constrained orchestrator** — so the LLM delegates work but never runs arbitrary commands.
- **Observable everything** — so a human watching the feed can cancel a bad self-deploy before it lands.

If you can watch Sovereign fix a bug in itself, push the commit, deploy the new version, and confirm healthy ticks — all in the activity feed — then V1 is done.

---

## Core Concepts

### The Tick

The orchestrator runs on a heartbeat — roughly once per minute. Each tick:

1. **Snapshot** — Gather the current state of all services, tasks, agents, and cloud resources.
2. **Evaluate** — Feed the snapshot to a fast LLM (Gemini Flash) to decide what actions to take.
3. **Delegate** — Spawn agents, send messages, update tasks.
4. **Post** — Publish an activity summarizing what happened this tick.

The tick is the atomic unit of orchestration. Between ticks, the orchestrator holds no state — everything is reconstructed from the activity stream stored in Redis.

### Entities

**Services** — Long-running deployments (Sprites, containers, VMs). Each has a desired state and an observed state. Sovereign reconciles the two.

**Tasks** — Units of work with a lifecycle: `open → assigned → in_progress → blocked → completed | failed | cancelled`. Tasks are created by humans, by agents, or by the orchestrator itself. A task is the fundamental request for action.

**Agents** — Ephemeral AI-powered processes that execute tasks. An agent is born with a purpose, given tools, and terminated when done. Agents can be:
- **Local subprocesses** — Run on the same machine as the orchestrator.
- **Sprites** — Deployed as Sprites (sprites.dev) — persistent microVMs with automatic dormancy.
- **Dormant** — Suspended and waiting for a message to resume (via Redis Pub/Sub).

**Cloud Resources** — The infrastructure itself: Sprites, Redis, storage buckets, secrets, DNS records. Sovereign tracks what exists and what should exist.

### Agent Lifecycle

```
spawn → initialize → execute → [dormant ↔ wake] → complete | fail
```

An agent:
1. Is spawned by the orchestrator with a task assignment.
2. Initializes its tools and context (Sprites API, git, API clients, etc.).
3. Executes its task, posting activity updates along the way.
4. May go **dormant** if blocked — parking itself and subscribing to a Redis channel for a wake signal.
5. On wake, resumes execution from its saved checkpoint.
6. On completion or failure, posts a final activity, marks the task, and terminates.

---

## Activity Sourcing

All coordination happens through **Activity Sourcing** — a pattern combining [Activity Streams 2.0](https://www.w3.org/TR/activitystreams-core/) vocabulary with Event Sourcing mechanics.

### Single Endpoint

Every actor in the system (orchestrator, agents, humans via the UI) posts activities to:

```
POST /outbox
```

This is the only write path. All state is derived from the ordered stream of activities.

### Outbox Contract

**ID ownership.** The client generates activity IDs using nanoids for uniqueness (e.g., `urn:sovereign:activity:V1StGXR8_Z5jdHi6B-myT`). The server validates that the ID is not already present in the stream and rejects duplicates with `409 Conflict`.

**Synchronous materialization.** `POST /outbox` appends the activity to the Redis stream AND runs the materializer in the same request. The response returns after both complete. This blocks the write path slightly but guarantees read-after-write consistency — if the POST succeeds, the materialized state is already updated. Optimize to async later if throughput becomes a concern.

**Serialization.** Omit absent optional properties rather than including them as `null`. In JSON-LD, absence and `null` are semantically equivalent. Keep payloads clean.

**Validation.** The outbox validates: required fields (`id`, `type`, `actor`, `published`), known activity types, valid URN format for IDs, and well-formed `sov:` extension properties. It does not validate ordering — Redis Streams are append-only and assign their own sequence IDs. Activities may have `published` timestamps in any order (agents and the orchestrator have different clocks).

**Authentication.** Deferred to post-V1. For V1, the outbox trusts the `actor` field. See Security Considerations.

### Activity Shape

Every activity follows the Activity Streams 2.0 structure:

```json
{
  "@context": [
    "https://www.w3.org/ns/activitystreams",
    {"sov": "https://sovereign.dev/ns#"}
  ],
  "id": "urn:sovereign:activity:a1b2c3",
  "type": "Create",
  "actor": "urn:sovereign:agent:deploy-xyz",
  "object": {
    "type": "Note",
    "content": "Deployment of service 'web-api' failed: missing dependency `libpq-dev`."
  },
  "target": "urn:sovereign:task:deploy-web-api",
  "published": "2026-03-08T14:32:00Z"
}
```

### Activity Types

Using standard Activity Streams vocabulary:

| Activity | Actor | Meaning |
|---|---|---|
| `Create` | any | Create a new task, service definition, or resource |
| `Update` | any | Update status, config, or metadata on an entity |
| `Add` | orchestrator | Assign a task — add it to an agent's task collection (`target`: agent's collection, `object`: task) |
| `Add` | agent | Append a log entry, artifact, or note to a task (`target`: task, `object`: note) |
| `Announce` | orchestrator | Broadcast a system-level event (tick summary, alert) |
| `Block` | agent | Signal that a task is blocked; agent goes dormant |
| `Undo` | any | Reverse a previous activity (cancel a task, roll back) |
| `Delete` | any | Remove a resource or mark something terminated |
| `Accept` | agent | Agent acknowledges task assignment |
| `Reject` | agent | Agent declines or fails a task |
| `Arrive` | agent | Agent has started and is ready |
| `Leave` | agent | Agent is terminating |

Note: `Add` is overloaded by design — AS2 distinguishes by `target`. The materializer dispatches as follows:

| `Add` target | Effect |
|---|---|
| An agent's task collection (URI ending in `:inbox` or agent URI) | **Assignment.** Set `sov:assignee` on the task, set `sov:status` to `assigned`. |
| A `sov:Task` URI | **Log entry.** Append the `object` (usually a `Note`) to the task's activity history. No state change on the task itself. |

Other activity types have straightforward dispatch: `Create` inserts a new entity hash, `Update` merges fields into an existing hash, `Arrive`/`Leave` toggle agent active status, `Block` sets agent status to `dormant`, etc.

### Materialized State

The activity stream is the source of truth. Materialized views are rebuilt from the stream:

- **Task list** — Current tasks with their statuses, derived from Create/Update/Add activities.
- **Agent registry** — Active agents, derived from Arrive/Leave activities.
- **Service catalog** — Known services and their states.
- **Resource inventory** — Cloud resources and their observed states.

These materializations live in Redis as hashes and sorted sets, updated synchronously on each `POST /outbox`. If materialized state is lost (Redis flush, key eviction, corruption), it can be fully rebuilt by replaying the activity stream from the beginning. The replay command is: `POST /rebuild`.

---

## Architecture

At the center sits the **Orchestrator**, a simple LLM that reads Activities from a queue and spawns agents to address them. Key principles:

- **Agents don't share context directly** — they send messages to each other
- **All agents share a Redis instance** — this becomes a sort of shared context
- **Not all agents are LLMs** — some are just workflow functions
- **Each agent is an actor** with a Status that the orchestrator reads
- **Every tick**, the orchestrator surveys system status and spawns agents to address needs
- **Agents can be exposed as services** — accessible as APIs (e.g., Prime as a service that creates tasks for other agents)

### Infrastructure

**Agent Runtime — Sprites** (sprites.dev, Fly.io product):
- Persistent microVMs with hardware-level isolation
- Checkpoint/restore, unique URLs, dormant when inactive
- See `docs/lore/sprites.md`

**Message Bus — Redis** (Fly Machine + Valkey or standard Redis):
- Standard Redis via `redis.asyncio` (redis-py) — full support for Streams, Pub/Sub, hashes, sorted sets
- Fly Machines with Valkey (~$2-3/mo) stays in Fly ecosystem alongside Sprites
- NATS as future direction if messaging becomes the bottleneck

### System Diagram

```
┌─────────────────────────────────────────────────────┐
│                    Sovereign UI                      │
│              (Lit Web Components)                    │
│         Activity Feed / Task Board / Logs           │
└──────────────────────┬──────────────────────────────┘
                       │ HTTP / SSE
┌──────────────────────▼──────────────────────────────┐
│                  Sovereign API                       │
│                   (FastAPI)                          │
│                                                      │
│  POST /outbox          — submit activities           │
│  GET  /feed            — activity stream (SSE)       │
│  GET  /tasks           — materialized task list      │
│  GET  /agents          — materialized agent list     │
│  GET  /services        — materialized service list   │
│  GET  /resources       — materialized resource list  │
│  POST /tick            — manually trigger a tick     │
└──────────────────────┬──────────────────────────────┘
                       │
           ┌───────────┼───────────────┐
           │           │               │
     ┌─────▼────┐ ┌────▼─────┐  ┌─────▼──────┐
     │  Redis   │ │ Orchestr │  │  Agent     │
     │          │ │  -ator   │  │  Spawner   │
     │ streams  │ │  (Tick)  │  │            │
     │ pubsub   │ │          │  │ local proc │
     │ hashes   │ │ snapshot │  │ sprite     │
     │          │ │ evaluate │  │            │
     └──────────┘ │ delegate │  └─────┬──────┘
                  └──────────┘        │
                                      │ spawns
                              ┌───────▼────────┐
                              │   Agents       │
                              │                │
                              │  each agent:   │
                              │  - has tools   │
                              │  - posts to    │
                              │    /outbox     │
                              │  - reads from  │
                              │    redis       │
                              │  - terminates  │
                              └────────────────┘
```

### Redis Layout

```
sovereign:stream              — Redis Stream of all activities (append-only log)
sovereign:tasks:{id}          — Hash: task state (JSON-serialized AS2 object)
sovereign:tasks:index         — Sorted set: tasks scored by updated_at as Unix epoch float
sovereign:agents:{id}         — Hash: agent state
sovereign:agents:active       — Set: currently active agent IDs
sovereign:services:{id}       — Hash: service state
sovereign:resources:{id}      — Hash: resource state
sovereign:inbox:{actor_id}    — List: pending messages for a specific agent
sovereign:channel:{topic}     — Pub/Sub channel for wake signals
sovereign:tick:last            — String: timestamp of last tick
sovereign:tick:lock            — String: distributed lock (SET NX EX), TTL = 2× tick_interval
```

All sorted sets use Unix epoch floats as scores (e.g., `1741443600.0` for a timestamp). The tick lock uses `SET key value NX EX ttl` — if the lock holder crashes mid-tick, the lock auto-expires after 2× the tick interval and the next instance can acquire it.

### Snapshot Assembly

At each tick, the orchestrator builds a snapshot:

```python
snapshot = {
    "timestamp": now(),
    "tasks": get_all_tasks(),         # from sovereign:tasks:index
    "agents": get_active_agents(),    # from sovereign:agents:active
    "services": get_all_services(),   # from sovereign:services:*
    "resources": get_all_resources(), # from sovereign:resources:*
    "recent_activities": get_recent_activities(limit=50),
}
```

This snapshot is serialized and sent to the LLM as context.

### LLM Decision

The orchestrator uses [DSPy](https://dspy.ai/) with a Gemini Flash backend. The decision logic is a typed DSPy signature, not a raw prompt:

```python
class TickAction(pydantic.BaseModel):
    """A single action the orchestrator can take."""
    action: Literal["spawn_agent", "send_message", "create_task", "update_task", "escalate", "noop"]
    task_id: str | None = None
    agent_type: str | None = None           # for spawn_agent
    runtime: str | None = None              # for spawn_agent
    agent_id: str | None = None             # for send_message
    content: str | None = None              # for send_message, create_task
    summary: str | None = None              # for create_task
    status: str | None = None               # for update_task
    reason: str | None = None               # for escalate, noop
    
class OrchestratorDecision(dspy.Signature):
    """Given the current system snapshot, decide what actions to take.
    
    You are the Sovereign orchestrator. Evaluate open tasks, active agents, 
    service health, and recent activity. Decide what needs doing now.
    
    Rules:
    - Only spawn agents for open/unassigned tasks.
    - Do not duplicate work already assigned to an active agent.
    - Escalate if a task has failed more than twice.
    - noop is a valid and common decision. Not every tick needs action.
    """
    snapshot: str = dspy.InputField(desc="JSON snapshot of all tasks, agents, services, resources, and recent activities")
    actions: list[TickAction] = dspy.OutputField(desc="List of actions to take this tick")
```

The orchestrator runs this as `dspy.ChainOfThought(OrchestratorDecision)`. DSPy handles structured output parsing. The orchestrator validates the returned actions against the current snapshot (e.g., rejects `spawn_agent` for a task that's already assigned) before executing them as activities posted to `/outbox`.

---

## Agent Types

Agents are defined as templates — a combination of a system prompt, a set of tools, and a runtime target.

### Built-in Agent Types

**deployer** — Deploys a service using the Sprites API. Tools: Sprites SDK, `git`, `docker`. Monitors deployment, checks logs on failure.

**scraper** — Runs a web scraping job. Tools: HTTP client, HTML parser, Redis client. Reads URLs from Redis, writes results back.

**coder** — Writes and commits code. Tools: `git`, file system, language runtimes. Can create PRs, run tests, push fixes.

**monitor** — Watches a resource and reports status. Tools: Sprites API, metrics APIs. Posts periodic health updates.

**researcher** — Gathers information from APIs and documents. Tools: HTTP client, search. Synthesizes findings into a task note.

### Custom Agents

Users can define custom agents as YAML:

```yaml
name: data-pipeline-runner
description: Executes data pipeline jobs and monitors completion
runtime: sprite
model: gemini/gemini-flash-latest
tools:
  - sprites_sdk
  - redis_client
system_prompt: |
  You are a data pipeline agent. Your job is to start and monitor
  a data pipeline job as specified in your task. Report progress every
  30 seconds. If the job fails, capture the error and report it.
```

---

## Provider Architecture

Sovereign is infrastructure-agnostic through a provider interface. V1 ships with a Sprites provider (sprites.dev / Fly.io).

```python
class Provider(Protocol):
    """Infrastructure provider interface."""

    async def list_services(self) -> list[Service]: ...
    async def deploy_service(self, spec: ServiceSpec) -> Service: ...
    async def destroy_service(self, service_id: str) -> None: ...

    async def list_resources(self) -> list[Resource]: ...
    async def provision_resource(self, spec: ResourceSpec) -> Resource: ...
    async def destroy_resource(self, resource_id: str) -> None: ...

    async def spawn_cloud_agent(self, spec: AgentSpec) -> Agent: ...
    async def get_agent_status(self, agent_id: str) -> AgentStatus: ...
    async def terminate_agent(self, agent_id: str) -> None: ...

    async def get_logs(self, target: str, since: datetime) -> list[LogEntry]: ...
```

**V1: Sprites Provider** — Sprites for services and agents (persistent microVMs with automatic dormancy, checkpoint/restore, unique URLs). Standard Redis for coordination (via `redis.asyncio`).

**Future:** Kubernetes, AWS, bare metal, local Docker, Google Cloud.

---

## The UI — The Feed

The UI is built with Lit web components using [Web Awesome](https://webawesome.com/) as the component library, and styled to feel like a real-time activity feed — part Twitter timeline, part ops dashboard. Web Awesome provides buttons, inputs, dialogs, tabs, and other standard UI primitives as web components — use them instead of building from scratch.

### Layout

```
┌──────────────────────────────────────────────────┐
│  Sovereign                          [Tick Now] ⚙ │
├────────────┬─────────────────────────────────────┤
│            │                                     │
│  FILTERS   │  ACTIVITY FEED                      │
│            │                                     │
│  □ Tasks   │  ┌─────────────────────────────┐    │
│  □ Agents  │  │ 🤖 orchestrator · 2m ago    │    │
│  □ System  │  │ Spawned agent deploy-xyz    │    │
│  □ Errors  │  │ to handle task #42          │    │
│            │  └─────────────────────────────┘    │
│  AGENTS    │  ┌─────────────────────────────┐    │
│            │  │ 🔧 deploy-xyz · 1m ago      │    │
│  ● deploy  │  │ Deployment failed: missing  │    │
│    -xyz    │  │ libpq-dev. Created task #43 │    │
│  ● scrape  │  │ Going dormant.              │    │
│    -batch  │  └─────────────────────────────┘    │
│  ○ coder   │  ┌─────────────────────────────┐    │
│    -fix43  │  │ 🤖 orchestrator · 45s ago   │    │
│            │  │ Assigned task #43 to new    │    │
│  TASKS     │  │ coder agent coder-fix43     │    │
│            │  └─────────────────────────────┘    │
│  #42 ● ip  │  ┌─────────────────────────────┐    │
│  #43 ● ip  │  │ 💻 coder-fix43 · 12s ago   │    │
│  #41 ✓     │  │ Fixed dependency in         │    │
│            │  │ requirements.txt. Pushed    │    │
│            │  │ to main. Waking deploy-xyz. │    │
│            │  └─────────────────────────────┘    │
│            │  ┌─────────────────────────────┐    │
│            │  │ 🔧 deploy-xyz · just now    │    │
│            │  │ Resuming deployment...      │    │
│            │  │ ✅ Service web-api live at   │    │
│            │  │ web-api.sprites.dev         │    │
│            │  └─────────────────────────────┘    │
│            │                                     │
├────────────┴─────────────────────────────────────┤
│  > Create a new task...                          │
└──────────────────────────────────────────────────┘
```

### Components

```
<sov-app>                    — Shell, routing, SSE connection
  <sov-feed>                 — Main activity timeline
    <sov-activity>           — Single activity card
  <sov-sidebar>              — Filters, agent list, task list
    <sov-agent-badge>        — Agent status indicator
    <sov-task-badge>         — Task status indicator
  <sov-task-detail>          — Expanded task view with full history
  <sov-agent-detail>         — Agent view with logs and activities
  <sov-service-detail>       — Service view with config and status
  <sov-command-bar>          — Task creation and command input
```

### Command Bar

The command bar posts a `Create` activity to `/outbox` with a `sov:Task` object. Minimal required input is the summary — the UI fills in the rest:

```json
{
  "type": "Create",
  "id": "urn:sovereign:activity:<nanoid>",
  "actor": "urn:sovereign:actor:human:local",
  "object": {
    "type": "sov:Task",
    "id": "urn:sovereign:task:<nanoid>",
    "summary": "Deploy web-api to production",
    "sov:status": "open"
  },
  "published": "<now>"
}
```

The `attributedTo`, `content`, `tag`, and other optional fields can be set from an expanded task creation form. The command bar is the fast path — type a summary, hit enter, task is open.

### Real-time Updates

The API serves an SSE endpoint at `GET /feed` that streams activities as they're posted. The UI subscribes on load and appends new activities to the feed in real time.

Each SSE event includes the Redis Stream ID as the event `id` field. On reconnection, the browser automatically sends `Last-Event-ID`, and the server replays all activities after that stream ID. This means dropped connections recover without gaps.

```javascript
const events = new EventSource('/feed');
events.addEventListener('activity', (e) => {
  // e.lastEventId is the Redis Stream ID (e.g., "1741443600123-0")
  const activity = JSON.parse(e.data);
  feedComponent.prepend(activity);
});
```

The `?since=` query parameter accepts a Redis Stream ID for initial backfill (e.g., `/feed?since=1741443600123-0`). If omitted, the feed starts from the current moment.

---

## API Routes

### Activities

| Method | Path | Description |
|---|---|---|
| `POST` | `/outbox` | Submit an activity. The single write endpoint. |
| `GET` | `/feed` | SSE stream of activities. Supports `?actor=`, `?type=`, `?since=` filters. |
| `GET` | `/activities` | Paginated activity history. |
| `GET` | `/activities/{id}` | Single activity by ID. |

### Materialized Views

| Method | Path | Description |
|---|---|---|
| `GET` | `/tasks` | List all tasks. Supports `?status=`, `?assignee=` filters. |
| `GET` | `/tasks/{id}` | Single task with full activity history. |
| `GET` | `/agents` | List all agents. Supports `?status=` filter. |
| `GET` | `/agents/{id}` | Single agent with activities and logs. |
| `GET` | `/services` | List all services. |
| `GET` | `/services/{id}` | Single service with status and config. |
| `GET` | `/resources` | List all cloud resources. |

### Orchestration

| Method | Path | Description |
|---|---|---|
| `POST` | `/tick` | Manually trigger an orchestration tick. |
| `POST` | `/rebuild` | Flush materialized state and replay the activity stream. |
| `GET` | `/snapshot` | Current system snapshot (what the orchestrator sees). |
| `GET` | `/health` | Health check (Redis connectivity, last tick timestamp). |

---

## Data Models

All entities are [Activity Streams 2.0](https://www.w3.org/TR/activitystreams-vocabulary/) objects. Standard AS2 properties are used wherever possible. Where no AS2 property or type fits, Sovereign defines extensions in the `sov:` namespace (`https://sovereign.dev/ns#`). Fields are multi-value by default per AS2 convention; fields marked **functional** are single-value only.

### Sovereign Extension Types

| Type | Extends | Description |
|---|---|---|
| `sov:Task` | `Object` | A unit of work with a lifecycle. |
| `sov:Agent` | `Application` | An ephemeral AI-powered process. Carries spawning, dormancy, and termination semantics beyond generic `Application`. |
| `sov:Service` | `Object` | A long-running deployment managed by Sovereign. |
| `sov:Resource` | `Object` | A cloud infrastructure resource. |

### Sovereign Extension Properties

These are the only non-standard properties Sovereign introduces. They are global — any object type may use them where semantically appropriate.

| Property | Type | Functional | Description |
|---|---|---|---|
| `sov:status` | string | yes | Lifecycle state of an entity. Values depend on object type. |
| `sov:assignee` | Link / string | yes | Agent assigned to a task. |
| `sov:agentType` | string | yes | Agent template: `deployer`, `coder`, `scraper`, `monitor`, etc. |
| `sov:runtime` | string | yes | Where an agent executes: `local`, `sprite`. |
| `sov:model` | string | yes | LLM model identifier (e.g. `gemini/gemini-flash-latest`). |
| `sov:pid` | integer | yes | OS process ID for local agents. |
| `sov:spriteId` | string | yes | Sprite name/identifier for remote agents. |
| `sov:desiredState` | object | yes | Target configuration for a service. |
| `sov:observedState` | object | yes | Actual observed configuration for a service. |
| `sov:provider` | string | yes | Infrastructure provider identifier (e.g. `sprites`). |
| `sov:kind` | string | yes | Resource type classifier (e.g. `redis`, `sprite`, `storage`). |
| `sov:config` | object | yes | Resource configuration blob. |

### Task

Type: `sov:Task` (extends `Object`)

A unit of work with a lifecycle.

```json
{
  "@context": [
    "https://www.w3.org/ns/activitystreams",
    {"sov": "https://sovereign.dev/ns#"}
  ],
  "type": "sov:Task",
  "id": "urn:sovereign:task:deploy-web-api",
  "summary": "Deploy web-api service to a Sprite",
  "content": "Build from github.com/org/web-api main branch. Deploy as a Sprite with HTTP access. Requires Redis connection string.",
  "sov:status": "in_progress",
  "sov:assignee": "urn:sovereign:agent:deploy-xyz",
  "context": "urn:sovereign:task:q1-infrastructure",
  "attributedTo": "urn:sovereign:actor:human:alice",
  "published": "2026-03-08T14:28:00Z",
  "updated": "2026-03-08T14:31:03Z",
  "tag": ["deploy", "web-api", "infrastructure"]
}
```

Standard AS2 properties: `id`, `summary`, `content` (full description of the work), `context` (parent task or effort), `attributedTo` (who created it), `published`, `updated`, `tag`.

`sov:status` values: `open` → `assigned` → `in_progress` → `blocked` → `completed` | `failed` | `cancelled`

### Agent

Type: `sov:Agent` (extends `Application`)

An ephemeral AI-powered process that executes a task. Derives from AS2 `Application` but carries agent-specific lifecycle semantics: spawning, dormancy, wake, and termination. As an actor type, each agent has an `inbox` (pending messages) and `outbox` (posted activities).

```json
{
  "@context": [
    "https://www.w3.org/ns/activitystreams",
    {"sov": "https://sovereign.dev/ns#"}
  ],
  "type": "sov:Agent",
  "id": "urn:sovereign:agent:deploy-xyz",
  "name": "deploy-xyz",
  "summary": "Deployer agent for web-api service",
  "sov:agentType": "deployer",
  "sov:status": "running",
  "sov:runtime": "local",
  "sov:model": "gemini/gemini-flash-latest",
  "sov:pid": 48291,
  "context": "urn:sovereign:task:deploy-web-api",
  "inbox": "urn:sovereign:agent:deploy-xyz:inbox",
  "outbox": "urn:sovereign:agent:deploy-xyz:outbox",
  "published": "2026-03-08T14:31:01Z",
  "updated": "2026-03-08T14:31:30Z"
}
```

Standard AS2 properties: `id`, `name`, `summary` (what this agent is doing), `context` (the task being executed), `inbox`, `outbox`, `published`, `updated`.

`sov:status` values: `starting` → `running` → `dormant` ↔ `running` → `completed` | `failed` | `terminated`

### Service

Type: `sov:Service` (extends `Object`)

A long-running deployment managed by Sovereign.

```json
{
  "@context": [
    "https://www.w3.org/ns/activitystreams",
    {"sov": "https://sovereign.dev/ns#"}
  ],
  "type": "sov:Service",
  "id": "urn:sovereign:service:web-api",
  "name": "web-api",
  "summary": "Main REST API for the product",
  "url": "https://web-api.sprites.dev",
  "sov:status": "running",
  "sov:provider": "sprites",
  "sov:desiredState": {
    "sprite_name": "web-api",
    "env": {"REDIS_URL": "secret:redis-url"}
  },
  "sov:observedState": {
    "checkpoint": "web-api-v42",
    "ready": true,
    "dormant": false
  },
  "published": "2026-01-15T10:00:00Z",
  "updated": "2026-03-08T14:33:10Z"
}
```

Standard AS2 properties: `id`, `name`, `summary`, `url` (live endpoint), `published`, `updated`.

`sov:status` values: `pending` | `deploying` | `running` | `degraded` | `stopped` | `unknown`

### Resource

Type: `sov:Resource` (extends `Object`)

A cloud infrastructure resource.

```json
{
  "@context": [
    "https://www.w3.org/ns/activitystreams",
    {"sov": "https://sovereign.dev/ns#"}
  ],
  "type": "sov:Resource",
  "id": "urn:sovereign:resource:redis-main",
  "name": "redis-main",
  "summary": "Shared Redis instance for state and pub/sub",
  "sov:kind": "redis",
  "sov:status": "ready",
  "sov:provider": "fly",
  "sov:config": {
    "tier": "free",
    "region": "global"
  },
  "published": "2026-02-01T08:00:00Z",
  "updated": "2026-03-08T12:00:00Z"
}
```

Standard AS2 properties: `id`, `name`, `summary`, `published`, `updated`.

`sov:status` values: `provisioning` | `ready` | `degraded` | `destroying` | `gone`

### Activity (recap)

Activities themselves are standard AS2. The `actor` is always an Agent or the orchestrator. The `object` is whatever was created or changed. The `target` is the entity being acted upon (usually a Task).

```json
{
  "@context": [
    "https://www.w3.org/ns/activitystreams",
    {"sov": "https://sovereign.dev/ns#"}
  ],
  "id": "urn:sovereign:activity:a1b2c3",
  "type": "Add",
  "actor": "urn:sovereign:agent:deploy-xyz",
  "object": {
    "type": "Note",
    "content": "Build failed. Root cause: missing dependency libpq-dev in Dockerfile."
  },
  "target": "urn:sovereign:task:deploy-web-api",
  "published": "2026-03-08T14:31:35Z"
}
```

Note: `actor`, `object`, and `target` may be either full embedded objects or URI references. The materializer resolves references when building views.

---

## Example Scenario

Here's the full lifecycle from the introduction, as activities:

```
14:30:00  orchestrator  Announce  "Tick #1042. 1 open task, 0 active agents."
14:30:01  orchestrator  Add       task:scrape-websites → scraper-batch-7's tasks
14:30:01  orchestrator  Create    agent:scraper-batch-7 (sprite)
14:30:05  scraper-7     Arrive    "Initialized. Reading websites-to-scrape from Redis."
14:30:06  scraper-7     Add       "Found 47 URLs to scrape."
14:30:45  scraper-7     Add       "Progress: 47/47 complete."
14:30:46  scraper-7     Update    task:scrape-websites → completed
14:30:46  scraper-7     Leave     "Task complete. Terminating."

14:31:00  orchestrator  Announce  "Tick #1043. 1 open task: deploy web-api."
14:31:01  orchestrator  Add       task:deploy-web-api → deploy-xyz's tasks
14:31:01  orchestrator  Create    agent:deploy-xyz (local)
14:31:03  deploy-xyz    Arrive    "Starting deployment of web-api from github.com/org/web-api."
14:31:30  deploy-xyz    Add       "Build failed. Checking logs..."
14:31:35  deploy-xyz    Add       "Root cause: missing dependency libpq-dev in Dockerfile."
14:31:36  deploy-xyz    Create    task:fix-dockerfile-web-api (parent: deploy-web-api)
14:31:36  deploy-xyz    Update    task:deploy-web-api → blocked
14:31:36  deploy-xyz    Block     "Waiting for fix-dockerfile-web-api to resolve."

14:32:00  orchestrator  Announce  "Tick #1044. 1 blocked, 1 open (fix-dockerfile-web-api)."
14:32:01  orchestrator  Add       task:fix-dockerfile-web-api → coder-fix43's tasks
14:32:01  orchestrator  Create    agent:coder-fix43 (local)
14:32:04  coder-fix43   Arrive    "Cloning repo. Analyzing Dockerfile."
14:32:20  coder-fix43   Add       "Added libpq-dev to Dockerfile. Running tests."
14:32:35  coder-fix43   Add       "Tests pass. Pushing to main."
14:32:40  coder-fix43   Update    task:fix-dockerfile-web-api → completed
14:32:40  coder-fix43   Update    "Sending wake signal to deploy-xyz."
14:32:41  coder-fix43   Leave     "Fix pushed. Terminating."

14:32:41  deploy-xyz    Update    "Received wake signal. Retrying deployment."
14:33:10  deploy-xyz    Add       "Build succeeded. Service is live."
14:33:10  deploy-xyz    Update    task:deploy-web-api → completed
14:33:10  deploy-xyz    Leave     "Deployment complete. Terminating."

14:33:00  orchestrator  Announce  "Tick #1045. 0 open tasks. All systems nominal."
```

---

## Configuration

```toml
# sovereign.toml

[sovereign]
tick_interval = 60              # seconds between ticks
model = "gemini/gemini-flash-latest"     # DSPy backend model for orchestrator
max_concurrent_agents = 10
log_level = "info"

[redis]
url = "redis://localhost:6379"
prefix = "sovereign"

[provider]
type = "sprites"

[provider.sprites]
token = "${SPRITES_TOKEN}"    # or set SPRITES_TOKEN env var

[ui]
host = "0.0.0.0"
port = 8080

[sovereign.self]
service_name = "sovereign"
repo = "github.com/org/sovereign"
sprite_name = "sovereign"
health_endpoint = "/health"
canary_ticks = 5
known_good_checkpoint = "known-good"
```

---

## Security Considerations

- Agents run in hardware-isolated Sprites (microVMs) — each agent is fully sandboxed.
- The orchestrator's LLM has a constrained action space. It cannot execute arbitrary commands — only the defined action types.
- Redis is internal only — not exposed to the internet.
- Sprites provide hardware-level isolation (dedicated microVM per agent), stronger than container-level isolation.
- Human override: any task can be `cancelled` by a human through the UI, which terminates the assigned agent.
- **Authentication is deferred to post-V1.** For V1, Sovereign runs as a single-user system on a private network. The outbox trusts the `actor` field in posted activities. The `/tick` and `/rebuild` endpoints are unprotected. Do not expose V1 to the public internet.

---

## Self-Iteration

Sovereign manages itself as a service in its own catalog. Its repo, Sprite, and health endpoint are declared in config. It treats itself like any other service it orchestrates — no special codepath, just a service entry that happens to be itself.

### The Self-Deploy Loop

1. A task appears (human-created or generated by a monitor): "Add rate limiting to /outbox."
2. Orchestrator spawns a **coder** agent. Agent clones the Sovereign repo, writes the code, runs tests, pushes to main.
3. Orchestrator sees the push (or the coder completes and creates a follow-up deploy task). Spawns a **deployer** agent targeting Sovereign's own Sprite.
4. Deployer checkpoints the current Sprite state, pulls new code, restarts the service. The Sprite persists state across restarts.
5. New Sovereign instance begins ticking. It reconstructs state from Redis. The deploy task is still in-progress.
6. Deployer monitors the new revision, confirms healthy ticks, marks the task complete.

The separation between coder and deployer is a natural review gate — writing the code and shipping it are distinct tasks with distinct agents.

### Safeguards

**Bad deploys that crash on startup are free.** The deployer checkpoints before deploying. If the new version crashes, it restores from the checkpoint. Sovereign keeps ticking. The deployer agent sees the failure and reports it.

**Subtle bugs are harder.** A change that passes health checks but corrupts tick logic could cause cascading bad decisions. Safeguards:

**Canary ticks.** After deploying a new version of itself, the deployer agent marks the task as "deployed — monitoring" rather than complete. It watches the next N ticks (configurable, default 5) for: error rate spikes, tick duration anomalies, Redis connectivity, and agent spawn failures. Only after N clean ticks does it mark complete.

**Known-good checkpoint.** Sovereign maintains a `known-good` checkpoint on its Sprite. Before deploying a new version, the deployer creates a checkpoint of the current running state. If canary monitoring detects degradation, it restores from the known-good checkpoint.

**Self-modification boundaries.** The orchestrator must never auto-generate tasks to fix itself in response to its own failures. If a tick fails or the orchestrator detects it is degraded, it escalates to a human — it does not spawn a coder agent to patch itself. Self-improvement only flows from explicit human tasks or well-bounded automated triggers (like dependency update schedules).

**Activity lineage.** Every activity in a self-deploy chain carries a `context` reference back to the originating task. If any activity in the chain looks unexpected, a human can trace the full lineage in the feed and cancel the chain.

### Self-Awareness Config

Sovereign knows its own identity through the `[sovereign.self]` config block. This is how it finds itself in the service catalog and knows which Sprite to target for self-deploys.

```toml
[sovereign.self]
service_name = "sovereign"
repo = "github.com/org/sovereign"
sprite_name = "sovereign"
health_endpoint = "/health"
canary_ticks = 5
```

---

## V1 Roadmap

Seven steps. Each is deployable and testable on its own. The feed comes early — it's the primary development tool for everything that follows.

---

### Step 1 — The Stream

The foundation. Redis activity stream, the `/outbox` POST endpoint, materializer that derives entity state from the activity log, and read endpoints for materialized views.

**Build:**
- Redis Stream append on `POST /outbox` with activity validation (AS2 shape, required fields, `sov:` extensions)
- Materializer: process activities to build/update Task, Agent, Service, Resource state in Redis hashes and sorted sets
- Read endpoints: `GET /tasks`, `GET /agents`, `GET /services`, `GET /resources`, `GET /activities`
- `POST /rebuild` to flush and replay materialized state from the stream
- `sovereign.toml` config loading (Redis connection, prefix)
- Pydantic models for all AS2 entity types

**Acceptance:**
- POST an activity with curl → it appears in `GET /activities`
- POST a `Create` activity with a `sov:Task` object → task appears in `GET /tasks` with correct materialized state
- POST an `Update` activity changing `sov:status` → task state updates accordingly
- POST an activity missing required fields (no `type`, no `actor`) → 422 with clear error
- POST an activity with a duplicate `id` → 409 Conflict
- `POST /rebuild` → flushes all materialized hashes and sorted sets, replays the stream, state is identical to before

---

### Step 2 — The Feed

Eyes on the system. SSE endpoint for real-time streaming and the Lit web component UI. From this point on, every subsequent step is developed while watching the feed.

**Build:**
- `GET /feed` SSE endpoint streaming activities in real time, with `?actor=`, `?type=`, `?since=` filters
- SSE `Last-Event-ID` support using Redis Stream IDs for gapless reconnection
- `<sov-app>` shell with SSE connection management
- `<sov-feed>` activity timeline with `<sov-activity>` cards
- `<sov-sidebar>` with filterable agent and task lists (`<sov-agent-badge>`, `<sov-task-badge>`)
- `<sov-command-bar>` for creating tasks (posts `Create` activity to `/outbox`)
- Basic styling — dark theme, monospace timestamps, status colors

**Acceptance:**
- Open the UI in a browser → existing activities render in the feed
- POST an activity with curl → it appears in the feed within 1 second without page refresh
- Create a task from the command bar → posts a `Create` activity with a `sov:Task` object to `/outbox` → task appears in sidebar and activity appears in feed
- Filter by actor or type → feed updates to show only matching activities
- Multiple browser tabs → all receive SSE updates
- SSE connection drops and reconnects with `Last-Event-ID` → missed activities are replayed without gaps

---

### Step 3 — The Tick

The orchestrator heartbeat. Snapshot assembly, LLM evaluation, action execution. No agent spawning yet — the orchestrator can create and update tasks, and post announcements.

**Build:**
- Snapshot assembly: read all materialized state into a single JSON document
- DSPy integration: `OrchestratorDecision` signature with Gemini Flash backend (see LLM Decision in spec)
- Action execution: validate LLM-returned `TickAction` list against current snapshot, execute as activities posted to `/outbox`
- Tick loop: configurable interval (default 60s), distributed lock via Redis (`SET NX EX`, TTL = 2× interval)
- `POST /tick` for manual trigger, `GET /snapshot` to inspect what the orchestrator sees
- Available actions (this step): `create_task`, `update_task`, `escalate`, `noop`

**Acceptance:**
- Start the orchestrator → it ticks on schedule, posting `Announce` activities each tick
- Create a task via the UI → next tick, orchestrator notices it and posts a decision (even if it's `noop` with reasoning)
- Hit `POST /tick` → tick runs immediately regardless of schedule
- `GET /snapshot` returns the same data the LLM sees
- Two instances running → only one acquires the tick lock; the other skips

---

### Step 4 — Local Agents

The first real work. Agent base class, tool registry, local subprocess spawner, and the `coder` agent type.

**Build:**
- Agent base class: boot → connect to Redis → read task → execute → post activities → terminate
- Tool registry: pluggable tools agents can use (initially: `git`, filesystem, shell commands)
- Local subprocess spawner: orchestrator forks a process running `python -m sovereign.agent.runner`
- `coder` agent type: clone a repo, make changes, run tests, commit, push
- New orchestrator action: `spawn_agent(task_id, agent_type, runtime="local")`
- Agent lifecycle activities: `Arrive`, `Add` (log entries), `Update` (task status), `Leave`

**Acceptance:**
- Create a task "fix typo in README of repo X" → orchestrator spawns a local coder agent
- Agent posts `Arrive` → visible in feed as it starts
- Agent posts `Add` notes as it works → progress visible in feed
- Agent completes → posts `Update` (task → completed), posts `Leave`, process exits
- Agent fails → posts `Reject` with error details, process exits, task marked failed
- All of the above is watchable in real time in the feed UI

---

### Step 5 — Dormancy & Wake

Agents can block and resume. This unlocks multi-agent collaboration — one agent creates a subtask, goes dormant, another agent picks it up, and wakes the first when done.

**Build:**
- `Block` activity type: agent publishes it when stuck, includes what it's waiting for
- Dormancy: agent serializes checkpoint state to Redis, subscribes to `sovereign:channel:{agent_id}`, parks
- Wake: another actor sends a message to the agent's inbox → published on the agent's channel → agent resumes
- New orchestrator action: `send_message(agent_id, content)`
- Subtask creation: agent posts `Create` for a new `sov:Task` with `context` pointing to parent task

**Acceptance:**
- Deploy scenario end-to-end: deployer agent hits a build failure → creates subtask → posts `Block` → goes dormant
- Orchestrator sees the new subtask on next tick → spawns a coder agent to fix it
- Coder agent completes the fix → orchestrator sends wake message to deployer
- Deployer resumes → retries → succeeds → marks parent task completed
- Full chain visible in the feed as a coherent narrative
- Dormant agent consumes zero CPU while waiting

---

### Step 6 — Sprite Agents

Agents run as Sprites (persistent microVMs) instead of local subprocesses. Same agent code, different runtime.

**Build:**
- Agent Sprite provisioning: orchestrator creates a Sprite via the Sprites API, executes the agent runner inside it
- Sprites provider: implement the provider protocol for `spawn_cloud_agent`, `get_agent_status`, `terminate_agent`, `get_logs`
- `scraper` agent type: read URLs from Redis, scrape, write results back
- `deployer` agent type: deploy services via Sprites API, monitor rollout
- Agent runtime selection: orchestrator decides local vs. sprite based on task type and config
- Checkpoint/restore: agents can checkpoint state before risky operations and restore on failure

**Acceptance:**
- Orchestrator spawns a scraper agent as a Sprite → Sprite runs, posts activities to Redis, completes
- Sprite agents go dormant when idle (no billing)
- Sprite agent failure → orchestrator sees it via provider status check, marks task failed
- `GET /agents/{id}` returns Sprite name and unique URL
- Mix of local and Sprite agents running simultaneously, all visible in the same feed

---

### Step 7 — Self-Iteration

Sovereign manages itself. The north star for V1.

**Build:**
- `[sovereign.self]` config: own service name, repo, Sprite name, health endpoint
- Sovereign registers itself as a `sov:Service` in its own catalog on startup
- Deployer agent: canary tick monitoring (watch N ticks post-deploy for errors)
- Known-good checkpoint: deployer creates a Sprite checkpoint before deploying, restores on degradation
- Self-modification boundaries: orchestrator refuses to auto-generate fix-myself tasks on self-failure; escalates to human
- `GET /health` endpoint for health checks

**Acceptance:**
- Create task "add rate limiting to /outbox" → coder agent clones Sovereign's repo, writes the code, pushes
- Deployer agent checkpoints current Sprite, pulls new code, restarts → Sovereign restarts on new code
- New Sovereign instance reconstructs state from Redis → tick resumes → deployer monitors canary ticks
- After N clean ticks → deployer marks task complete
- Bad deploy (crash on startup) → deployer restores from checkpoint → reports failure → traffic stays on old version
- Subtle bad deploy (tick errors spike) → deployer detects degradation → restores checkpoint → reports failure
- Orchestrator tick fails → escalates to human, does NOT try to fix itself
- The entire sequence is watchable in the feed

---

### Deferred (post-V1)

- Multi-provider support (Kubernetes, AWS, Google Cloud, bare metal, local Docker)
- Agent type marketplace / custom agent YAML loading
- Authentication and multi-user access
- Persistent activity storage beyond Redis stream trimming
- Cost tracking and budget limits
- Mobile UI

---

*Custodimus.*

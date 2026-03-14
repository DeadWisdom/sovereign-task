# Python Structured Logging: Libraries, Patterns, and AI-Agent Readability

researched: 2026-02-12
status: complete
tags: python, logging, structlog, loguru, logfire, pydantic, opentelemetry, fastapi, google-cloud, claude-code, observability

## Executive Summary

**structlog** remains the strongest pure logging library for structured JSON output, processor composability, and async performance. However, **Pydantic Logfire** deserves serious consideration as a more comprehensive solution -- it wraps OpenTelemetry to provide structured logging, distributed tracing, and metrics in a single SDK with an exceptionally ergonomic API. Logfire's SDK is open source (MIT), integrates natively with FastAPI and Pydantic, and can be pointed at any OpenTelemetry-compatible backend (Jaeger, Grafana Tempo, etc.) without using the Logfire cloud service. The trade-off: the Logfire cloud UI (SQL querying, live view, dashboards) is the product's strongest feature, and you lose it when going fully self-hosted unless you pay for the Enterprise tier. For projects already in the Pydantic/FastAPI ecosystem, Logfire offers the lowest-friction path to full observability. For projects that need only structured log output without traces/spans, structlog remains the leaner choice.

## Background

Structured logging replaces free-form text log messages with key-value event dictionaries (typically serialized as JSON). This makes logs queryable, aggregatable, and parseable by machines -- including LLM agents like Claude Code that need to read and reason about application behavior from log output.

Python's standard library `logging` module does not natively produce structured output. It requires either a custom `Formatter` subclass or a third-party library to emit JSON. The ecosystem has converged on a few main options.

## The Contenders

### 1. structlog

**What it is**: A structured logging library built around a processor pipeline. Each log event passes through a chain of functions (processors) that can enrich, filter, transform, or format the event before output.

**Current version**: 25.5.0 (Oct 2025)
**Weekly PyPI downloads**: ~3.7 million
**GitHub stars**: ~4,500
**License**: Apache 2.0 / MIT

**Key characteristics**:
- Structured-first: events are dictionaries from the start, not strings with formatting applied after the fact
- Processor pipeline: completely composable chain of `(logger, method_name, event_dict) -> event_dict` functions
- ContextVars support: first-class integration with Python's `contextvars` for async-safe request-scoped context
- Stdlib interop: can wrap or replace `logging.Logger`, meaning third-party libraries using stdlib logging can be captured
- Dual output: colorized human-readable console output in development, JSON in production, switched via configuration
- Performance: supports `orjson` or `msgspec` as JSON serializers via `JSONRenderer(serializer=...)`, with `BytesLoggerFactory` to avoid encoding overhead

**Typical usage**:
```python
import structlog

# Configuration (once at startup)
structlog.configure(
    processors=[
        structlog.contextvars.merge_contextvars,
        structlog.processors.add_log_level,
        structlog.processors.TimeStamper(fmt="iso"),
        structlog.processors.StackInfoRenderer(),
        structlog.processors.format_exc_info,
        structlog.processors.JSONRenderer(),  # or JSONRenderer(serializer=orjson.dumps)
    ],
    logger_factory=structlog.PrintLoggerFactory(),
    cache_logger_on_first_use=True,
)

# Usage
log = structlog.get_logger()
log = log.bind(user_id="u-123", request_id="req-abc")
log.info("order_placed", order_id="ord-456", total=99.50)
# Output: {"user_id": "u-123", "request_id": "req-abc", "event": "order_placed", "order_id": "ord-456", "total": 99.5, "level": "info", "timestamp": "2026-02-11T..."}
```

### 2. Loguru

**What it is**: A "batteries-included" logging library that replaces stdlib logging with a single `logger` object and a powerful `add()` method for configuring sinks.

**Current version**: 0.7.x (2024-2025)
**Weekly PyPI downloads**: ~13.5 million
**GitHub stars**: ~14,000+
**License**: MIT

**Key characteristics**:
- Zero-config start: `from loguru import logger` and you are logging immediately
- Single `logger` object: no getLogger(), no handler/formatter juggling
- `serialize=True` flag: instant JSON output via `logger.add(sys.stdout, serialize=True)`
- Exception handling: automatic rich tracebacks with variable values
- Async support: `enqueue=True` pushes to an in-memory queue with background thread I/O
- Contextual logging via `logger.bind()` and `logger.contextualize()`

**Typical usage**:
```python
from loguru import logger
import sys

# Configuration
logger.remove()  # Remove default stderr sink
logger.add(sys.stdout, serialize=True, level="INFO")

# Usage
logger.bind(user_id="u-123").info("order_placed", order_id="ord-456")
```

**Trade-offs vs structlog**:
- Much easier to get started (lower configuration overhead)
- Less composable: no processor pipeline, so custom enrichment requires intercepting at sink level
- `serialize=True` dumps the entire LogRecord as JSON, which includes many internal fields; extracting a clean, minimal JSON structure requires a custom `format` function or `patching`
- Stdlib interop requires an `InterceptHandler` shim that routes `logging.Logger` calls to Loguru
- Not as naturally structured: the primary API is `logger.info("message")` not `logger.info("event_name", key=value)`

### 3. python-json-logger

**What it is**: A lightweight `logging.Formatter` subclass that outputs JSON. It sits on top of Python's stdlib logging.

**Current version**: 3.x (Oct 2025, maintained by nhairs fork)
**License**: BSD

**Key characteristics**:
- Minimal footprint: just a formatter, not a replacement for the logging system
- Stdlib-native: works with existing `logging.getLogger()`, handlers, filters, etc.
- Simple JSON output: converts LogRecord fields to JSON

**When to use**: If you want JSON output with minimal changes to an existing stdlib-logging codebase and do not need the richer features of structlog or loguru. Good for small projects or when adding structured logging incrementally.

**Limitation**: No processor pipeline, no built-in context propagation, no async-specific features. You are still working within the constraints of stdlib logging's LogRecord model.

### 4. stdlib logging with a custom JSONFormatter

**What it is**: Rolling your own `logging.Formatter` that calls `json.dumps()` on a dict built from `LogRecord` attributes.

**When to use**: When you cannot add any dependencies. This is viable but requires more boilerplate and you lose the ergonomic and performance benefits of purpose-built libraries.

### 5. Pydantic Logfire

**What it is**: An observability platform and SDK built by the Pydantic team as an opinionated wrapper around OpenTelemetry. It provides structured logging, distributed tracing, and metrics with a developer experience optimized for the Pydantic/FastAPI ecosystem.

**Current version**: 4.x (actively released, ~149 releases as of Feb 2026)
**GitHub stars**: ~3,600
**License**: SDK is MIT (open source); cloud platform/backend is proprietary
**PyPI package**: `logfire`

**Key characteristics**:
- Full observability: logs, traces, spans, and metrics in one SDK
- OpenTelemetry under the hood: all data is standard OTel, exportable to any compatible backend
- Native integrations with stdlib logging, structlog, and loguru
- First-class FastAPI instrumentation via `logfire.instrument_fastapi()`
- Pydantic model validation telemetry built in
- Python objects (dicts, dataclasses, Pydantic models, DataFrames) are intelligently serialized to structured JSON attributes
- Hosted cloud platform with SQL querying, live view, and dashboards
- Can be used without Logfire cloud by exporting to any OTel backend

**When to use**: When you want structured logging AND tracing/observability in one package, especially if you are already in the Pydantic/FastAPI ecosystem. Logfire is both a logging library and an observability platform. It can replace structlog for log emission while also giving you distributed tracing, or it can complement structlog via `StructlogProcessor`.

See the **Deep Dive: Pydantic Logfire** section below for thorough coverage.

## Comparison Matrix

| Criterion                    | structlog         | Loguru            | python-json-logger | stdlib custom |
|------------------------------|-------------------|-------------------|---------------------|---------------|
| Structured-first design      | Yes               | Partial           | Partial             | No            |
| Setup complexity             | Medium            | Low               | Low                 | Medium-High   |
| Processor pipeline           | Yes               | No                | No                  | No            |
| ContextVars (async-safe)     | First-class       | Via contextualize | Manual              | Manual        |
| JSON output quality          | Clean, minimal    | Verbose (full record) | Clean           | DIY           |
| Custom serializer (orjson)   | Built-in support  | Via format func   | Limited             | DIY           |
| Stdlib interop               | Excellent         | Via shim          | Native              | Native        |
| FastAPI integration          | Well-documented   | Well-documented   | Basic               | DIY           |
| GCP integration              | structlog-gcp pkg | Manual            | Manual              | Manual        |
| Community/ecosystem          | Strong            | Largest           | Moderate            | N/A           |
| Performance (async)          | Best (ContextVars O(1)) | Good (enqueue) | N/A             | Baseline      |

## FastAPI Integration

### structlog + FastAPI (Recommended Pattern)

The standard pattern uses middleware to bind request context via ContextVars:

```python
import uuid
import structlog
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.requests import Request

class LoggingMiddleware(BaseHTTPMiddleware):
    async def dispatch(self, request: Request, call_next):
        structlog.contextvars.clear_contextvars()
        structlog.contextvars.bind_contextvars(
            request_id=str(uuid.uuid4()),
            method=request.method,
            path=request.url.path,
        )
        response = await call_next(request)
        structlog.contextvars.bind_contextvars(status_code=response.status_code)
        log = structlog.get_logger()
        log.info("request_completed")
        return response
```

**Important caveat**: In Starlette/FastAPI, ContextVars set in synchronous contexts may not be visible in async contexts and vice versa due to different concurrency models. This is a known issue (FastAPI #4696). The workaround is to ensure your middleware and handlers use the same concurrency model, or use structlog's `bind()` on the logger instance directly for cross-boundary context.

Configuration should be initialized early (in `__init__.py` or a `configure_logging()` function called at app startup). The `merge_contextvars` processor must be the first in the chain.

### Uvicorn Log Unification

Both structlog and loguru require intercepting Uvicorn's internal logging to unify output format. With structlog, this means configuring stdlib logging to route through structlog's `ProcessorFormatter`. Several well-tested gists and guides exist for this (see Sources).

## Google Cloud Logging Integration

### structlog-gcp (Recommended)

The `structlog-gcp` package provides processors that format structlog output according to Google Cloud Logging's expected JSON structure:

```python
import structlog
import structlog_gcp

processors = structlog_gcp.build_processors(
    service="my-service",
    version="v1.2.3",
)
structlog.configure(processors=processors)
```

This automatically:
- Translates Python log levels to GCP equivalents
- Formats JSON according to GCP's `jsonPayload` spec
- Routes exceptions and CRITICAL messages to Google Error Reporting
- Preserves bound context in the structured payload

### google-cloud-logging (Stdlib)

Google's own `google-cloud-logging` library provides `StructuredLogHandler` which prints JSON to stdout for the GCP logging agent to ingest. It is the default handler on Cloud Run, Cloud Functions, and GKE. This works with stdlib logging and can be combined with structlog via structlog's stdlib integration layer.

### Direct JSON to stdout

On Cloud Run and Cloud Functions, any JSON printed to stdout with the correct field names (`severity`, `message`, `logging.googleapis.com/trace`, etc.) is automatically parsed by the logging agent. This means structlog with the right processors can work without any GCP-specific library.

## AI-Agent Readability: Optimizing Logs for Claude Code

This is the most novel aspect of the inquiry. When Claude Code (or any LLM agent) reads logs to debug issues, diagnose failures, or understand application behavior, certain log characteristics matter more than they do for human readers or traditional log aggregation.

### What Makes Logs LLM-Parseable

1. **Consistent JSON structure**: Every log line should be a valid JSON object with the same top-level keys. LLMs parse consistent schemas more reliably than varying formats.

2. **Semantic event names**: Use `"event": "order_placed"` not `"message": "An order was placed by the user"`. Event names as identifiers let the LLM categorize and correlate without natural language parsing.

3. **Flat key-value context**: `"user_id": "u-123", "order_id": "ord-456"` is better than `"context": {"user": {"id": "u-123"}}`. Flat structures are easier for LLMs to extract facts from.

4. **Correlation IDs**: `request_id`, `trace_id`, and `span_id` let the LLM follow a single request across log lines. This is critical for debugging.

5. **Explicit error context**: When logging errors, include `"error_type": "ValueError"`, `"error_message": "..."`, and `"stack_trace": "..."` as separate fields rather than a single formatted string.

6. **Timestamps in ISO 8601**: `"timestamp": "2026-02-11T14:30:00Z"` is unambiguous and parseable.

7. **Minimal noise**: Exclude internal Python logging metadata (logger name, line number, thread ID) from production JSON unless debugging. These fields add token overhead without helping an LLM reason about application behavior.

### structlog's Advantage for AI Readability

structlog's processor pipeline naturally produces this kind of output because:
- Events are dictionaries from the start (not strings with metadata bolted on)
- You control exactly which fields appear via processors
- The `JSONRenderer` produces clean, flat JSON by default
- Custom processors can normalize error formats, redact sensitive data, or add semantic tags

### Recommended Log Schema for Claude Code Consumption

```json
{
  "timestamp": "2026-02-11T14:30:00.123Z",
  "level": "error",
  "event": "payment_failed",
  "request_id": "req-abc-123",
  "user_id": "u-456",
  "order_id": "ord-789",
  "error_type": "StripeCardError",
  "error_message": "Your card was declined.",
  "amount_cents": 9950,
  "currency": "usd",
  "retry_count": 2
}
```

An LLM reading this can immediately identify: what happened, who was affected, what the error was, and what the application state was -- without parsing prose.

### Anti-Patterns for AI Readability

- `"message": "Payment of $99.50 failed for user u-456 on order ord-789 because: Your card was declined."` -- all the data is buried in a string requiring NLP to extract
- Nested structures with inconsistent nesting depth
- Log lines that are not valid JSON (mixed text + JSON)
- Overly verbose records with 30+ fields of internal metadata

## Performance Considerations

### JSON Serializer Choice

structlog's `JSONRenderer` accepts a `serializer` parameter. The stdlib `json.dumps` is the slowest option:

| Serializer | Relative Speed (encode) | Notes |
|------------|------------------------|-------|
| `json.dumps` (stdlib) | 1x (baseline) | Always available |
| `orjson.dumps` | ~4-6x faster | Returns bytes; use `BytesLoggerFactory` |
| `msgspec.json.encode` | ~6-9x faster | Returns bytes; also validates schemas |

For high-throughput services, switching to `orjson` or `msgspec` is a meaningful optimization. Configuration:

```python
import orjson
structlog.configure(
    processors=[...structlog.processors.JSONRenderer(serializer=orjson.dumps)],
    logger_factory=structlog.BytesLoggerFactory(),
)
```

### Async Performance

structlog with ContextVars shows the best async performance characteristics:
- ContextVars use O(1) snapshot/merge vs thread-local's locking
- Benchmarks show 2.6x throughput and 3.6x lower latency vs baselines in high-concurrency async scenarios
- stdlib logging hits GIL contention above ~500K logs/sec
- `cache_logger_on_first_use=True` eliminates repeated logger construction overhead

## Practical Recommendation

### For the Crown's Projects (FastAPI + GCP + Claude Code readability)

**Use structlog** with the following configuration:

```python
import structlog
import orjson  # or msgspec

def configure_logging(*, development: bool = False):
    """Call once at application startup."""
    shared_processors = [
        structlog.contextvars.merge_contextvars,
        structlog.processors.add_log_level,
        structlog.processors.TimeStamper(fmt="iso"),
        structlog.processors.StackInfoRenderer(),
        structlog.processors.format_exc_info,
    ]

    if development:
        # Human-readable colorized output for local dev
        structlog.configure(
            processors=shared_processors + [
                structlog.dev.ConsoleRenderer(),
            ],
            logger_factory=structlog.PrintLoggerFactory(),
            cache_logger_on_first_use=True,
        )
    else:
        # Clean JSON for production / Claude Code consumption
        structlog.configure(
            processors=shared_processors + [
                structlog.processors.JSONRenderer(serializer=orjson.dumps),
            ],
            logger_factory=structlog.BytesLoggerFactory(),
            cache_logger_on_first_use=True,
        )
```

For GCP deployment, swap in `structlog-gcp`:

```python
import structlog_gcp

def configure_logging_gcp():
    processors = structlog_gcp.build_processors(
        service="my-service",
        version="v1.0.0",
    )
    structlog.configure(processors=processors)
```

**Why not Loguru?** Loguru is excellent for quick scripts and smaller projects. Its `serialize=True` mode dumps the entire internal LogRecord as JSON, which includes many fields irrelevant to application debugging (`_name`, `_file`, `_line`, `_function`, `_module`, `_process`, `_thread`, etc.). Getting clean, minimal JSON from Loguru requires writing a custom format function, at which point you are reinventing structlog's processor pipeline with less composability. For production services where log structure matters, structlog's explicit pipeline is the better fit.

**Why not python-json-logger?** It is a good minimal option but provides no context propagation, no processor pipeline, and no async-specific features. It is a formatter, not a framework.

## LLM Observability: Beyond Logging

For AI/LLM application observability specifically (tracing token usage, latency, prompt/response pairs), structured logging is necessary but not sufficient. The emerging ecosystem includes:

- **Pydantic Logfire**: OpenTelemetry-based platform with SQL querying, Pydantic model validation telemetry, and native PydanticAI integration (see deep dive below)
- **Langfuse**: Open-source LLM observability with `@observe()` decorator, traces, and prompt management
- **Datadog LLM Observability**: Enterprise tracing across AI agent steps
- **Arize / Phoenix**: Open-source AI observability with OpenInference standard

These tools complement structured logging rather than replacing it. A typical stack might be: structlog for application logs + Logfire or Langfuse for LLM-specific telemetry. With Logfire, a single SDK can serve both roles.

---

## Deep Dive: Pydantic Logfire

*Added 2026-02-12. This section provides thorough coverage of Logfire as requested, covering its logging model, self-hosting options, FastAPI integration, and comparison to structlog + OTel.*

### What Logfire Actually Is

Logfire is two things:

1. **An open-source Python SDK** (`pip install logfire`, MIT license) that wraps OpenTelemetry to provide a high-level API for emitting structured logs, creating spans/traces, and recording metrics. The SDK handles OTel configuration, context propagation, and data serialization so you do not have to wrestle with OpenTelemetry's notoriously verbose API directly.

2. **A hosted observability platform** (proprietary, closed-source backend) that ingests OTel data and provides a web UI with SQL-based querying, real-time live view, custom dashboards, and LLM-specific panels (token usage, prompt/response inspection).

The SDK can be used independently of the platform. This is the crucial architectural fact.

### How Logfire Handles Structured Logging

#### Direct API (Logfire-native logging)

Logfire provides its own logging methods that create OpenTelemetry spans under the hood:

```python
import logfire

logfire.configure()

# Simple structured log -- each kwarg becomes a span attribute
logfire.info("order_placed", order_id="ord-456", total=99.50, user_id="u-123")

# Message templates with f-string-style interpolation
logfire.info("Hello, {name}!", name="Destiny")

# All standard levels: trace, debug, info, notice, warn, error, fatal
logfire.error("payment_failed", error_type="StripeCardError", amount_cents=9950)

# Tags for categorization
logfire.info("cache_hit", _tags=["performance", "redis"], key="user:123")
```

Every `logfire.info()` / `logfire.error()` / etc. call creates an OpenTelemetry span (technically a "log span" with zero duration). Keyword arguments become span attributes, serialized to JSON. Python objects -- dicts, lists, dataclasses, Pydantic models, DataFrames -- are intelligently serialized, not just `str()`-ed.

#### Spans and Traces (beyond flat logs)

The distinguishing feature over pure logging libraries is first-class span/trace support:

```python
import logfire

logfire.configure()

# Context manager span -- measures duration, creates parent-child relationships
with logfire.span("process_order", order_id="ord-456"):
    logfire.info("validating_payment")
    # ... payment logic ...
    logfire.info("sending_confirmation_email")
    # Any logs inside this block are children of the "process_order" span
```

Spans nest. Any `logfire.info()` or `logfire.span()` calls inside a `with logfire.span(...)` block become children of that span. This creates the trace tree that makes distributed tracing useful -- you can see the full call hierarchy of a request, with timing for each step.

You can also set attributes after span creation:

```python
with logfire.span("fetch_user") as span:
    user = db.get_user(user_id)
    span.set_attribute("user_role", user.role)
```

#### Integration with stdlib logging

Logfire provides `LogfireLoggingHandler`, a standard `logging.Handler` subclass that routes stdlib log records into Logfire as OTel spans:

```python
from logging import basicConfig, getLogger
import logfire

logfire.configure()
basicConfig(handlers=[logfire.LogfireLoggingHandler()])

logger = getLogger(__name__)
logger.error("Something went wrong: %s", "details here")
# This log record is now an OTel span visible in Logfire or any OTel backend
```

This is how you capture logs from third-party libraries that use stdlib logging (uvicorn, SQLAlchemy, httpx, etc.) without modifying them.

#### Integration with structlog

Logfire provides `StructlogProcessor` (also exported as `LogfireProcessor`) that plugs into structlog's processor chain:

```python
import structlog
import logfire

logfire.configure()

structlog.configure(
    processors=[
        structlog.contextvars.merge_contextvars,
        structlog.stdlib.add_log_level,
        structlog.processors.TimeStamper(fmt="iso"),
        logfire.StructlogProcessor(),          # <-- sends to Logfire/OTel
        structlog.processors.JSONRenderer(),   # <-- still outputs JSON locally
    ],
    logger_factory=structlog.PrintLoggerFactory(),
    cache_logger_on_first_use=True,
)

log = structlog.get_logger()
log.info("order_placed", order_id="ord-456")
# This event is now BOTH printed as local JSON AND sent as an OTel span
```

This is the "complement structlog" pattern: keep structlog for local log emission with its clean JSON output, but also pipe everything through to Logfire/OTel for centralized observability. The structlog processor pipeline still controls local formatting; Logfire captures the structured data in parallel.

#### Integration with Loguru

```python
from loguru import logger
import logfire

logfire.configure()
logger.configure(handlers=[logfire.loguru_handler()])

logger.info("Hello, {name}!", name="World")
# Loguru output is now also an OTel span
```

### Using Logfire WITHOUT the Cloud Service

This is the second critical question. The answer is: **yes, fully supported, with clear trade-offs**.

#### Option 1: Point at any OTel-compatible backend

The Logfire SDK exports standard OpenTelemetry data (traces, metrics, logs) using OTLP over HTTP with Protobuf encoding. You can redirect it to any backend that accepts OTLP:

```python
import os
import logfire

# Point at your own backend
os.environ["OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"] = "http://localhost:4318/v1/traces"
os.environ["OTEL_EXPORTER_OTLP_METRICS_ENDPOINT"] = "http://localhost:4318/v1/metrics"
os.environ["OTEL_EXPORTER_OTLP_LOGS_ENDPOINT"] = "http://localhost:4318/v1/logs"

logfire.configure(
    service_name="my-service",
    send_to_logfire=False,        # <-- disables sending to Logfire cloud
)

with logfire.span("doing_work"):
    logfire.info("step_one_complete")
```

The key parameter is `send_to_logfire=False`. Without it, data is sent to **both** your custom backend and Logfire cloud (dual export). Setting it to `False` means data goes only to your specified endpoints.

You can also use the base endpoint environment variable:
```bash
export OTEL_EXPORTER_OTLP_ENDPOINT=http://localhost:4318
# SDK automatically appends /v1/traces, /v1/metrics, /v1/logs
```

**Important**: Data is encoded using Protobuf (not JSON) and sent over HTTP (not gRPC). Your backend must support OTLP/HTTP with Protobuf. Most modern OTel backends do.

#### Option 2: Jaeger

```bash
# Start Jaeger with OTLP HTTP support
docker run --rm -p 16686:16686 -p 4318:4318 jaegertracing/all-in-one:latest
```

```python
import os
import logfire

os.environ["OTEL_EXPORTER_OTLP_TRACES_ENDPOINT"] = "http://localhost:4318/v1/traces"

logfire.configure(
    service_name="my-service",
    send_to_logfire=False,
)
```

View traces at `http://localhost:16686`. Jaeger gives you trace visualization but not SQL querying over logs, dashboards, or LLM panels.

#### Option 3: Grafana Tempo + Loki + Grafana

For a full self-hosted observability stack, route OTel data through an OpenTelemetry Collector to Grafana Tempo (traces), Loki (logs), and Prometheus (metrics). The Logfire SDK just needs to point at the collector's OTLP endpoint.

#### Option 4: otel-tui (lightweight local development)

For local development without any cloud dependency:

```bash
docker run --rm -p 4318:4318 ymtdzzz/otel-tui:latest
```

This gives you a terminal-based OTel viewer. Useful for quickly seeing what spans your app is producing.

#### Option 5: Self-hosted Logfire (Enterprise)

Pydantic offers a self-hosted Logfire deployment via an official Helm chart for Kubernetes. This gives you the full Logfire platform (UI, SQL querying, dashboards, live view) running on your own infrastructure.

**Architecture**: The self-hosted deployment includes multiple services (ingestion, query API, backend, cache, maintenance workers) and requires:
- 3 separate PostgreSQL databases (crud, ff, dex) with `intarray` and `btree_gist` extensions
- S3-compatible object storage for Parquet data files
- Dex for authentication
- Kubernetes (Helm chart)

**Availability**: Enterprise plan only. Contact sales@pydantic.dev. Not available on the free or Team tiers.

#### What You Lose Without Logfire Cloud

| Feature | With Logfire Cloud | With Generic OTel Backend | With Self-Hosted Enterprise |
|---------|-------------------|--------------------------|----------------------------|
| SDK (logging, spans, instrumentation) | Yes | Yes | Yes |
| Structured data serialization | Yes | Yes | Yes |
| FastAPI auto-instrumentation | Yes | Yes | Yes |
| Pydantic validation telemetry | Yes | Yes (data exported as OTel) | Yes |
| SQL querying over traces/logs | Yes | No (depends on backend) | Yes |
| Live view (real-time trace stream) | Yes | No (depends on backend) | Yes |
| Custom dashboards | Yes | No (use Grafana etc.) | Yes |
| LLM panels (token usage, prompts) | Yes | No | Yes |
| AI-powered SQL generation | Yes | No | Yes |
| Alerting | Yes | No (use Grafana etc.) | Yes |
| Data export API (JSON, Arrow, CSV) | Yes | Depends on backend | Yes |
| Free tier (10M spans/month) | Yes | N/A | N/A |

**Summary**: The SDK works identically regardless of backend. What you lose is the Logfire-specific UI and querying features. If you use Jaeger or Grafana, you get their respective UIs instead. The Logfire cloud UI is genuinely excellent (SQL over traces is rare and powerful), so the loss is real -- but you are not locked in.

### Logfire + FastAPI Integration

This is where Logfire shines relative to structlog's manual middleware approach:

```python
from fastapi import FastAPI
import logfire

app = FastAPI()
logfire.configure()
logfire.instrument_fastapi(app)

@app.get("/orders/{order_id}")
async def get_order(order_id: str):
    logfire.info("fetching_order", order_id=order_id)
    # ... business logic ...
    return {"order_id": order_id, "status": "shipped"}
```

`logfire.instrument_fastapi(app)` automatically:
- Creates a span for each HTTP request with method, path, status code, and duration
- Captures `fastapi.arguments.values` -- a dict of endpoint argument names mapped to their parsed and validated values (leveraging Pydantic)
- Captures `fastapi.arguments.errors` -- validation errors for invalid inputs
- Propagates trace context across async calls

Optional enhanced mode:
```python
logfire.instrument_fastapi(app, extra_spans=True)
# Adds child spans for argument parsing and endpoint function execution
```

Custom attribute mapping:
```python
def custom_attrs(request, attrs):
    # attrs has 'values' and 'errors' keys
    return {
        "user_agent": request.headers.get("user-agent"),
        "api_version": request.headers.get("x-api-version"),
    }

logfire.instrument_fastapi(app, request_attributes_mapper=custom_attrs)
```

**Comparison to structlog + middleware**: With structlog, you write manual middleware to bind ContextVars, handle Uvicorn log interception, and configure the processor chain. With Logfire, `logfire.instrument_fastapi(app)` is a single line that gives you request tracing, argument capture, validation error logging, and proper OTel context propagation. The ergonomic difference is substantial.

### Logfire vs structlog + OpenTelemetry Directly

This is the key architectural comparison. Both approaches produce OpenTelemetry data. The question is how you get there.

#### structlog + OTel (manual assembly)

```python
# You need to configure:
# 1. structlog processor chain
# 2. OpenTelemetry TracerProvider, SpanProcessor, Exporter
# 3. OTel resource with service name
# 4. OTel log bridge (LoggerProvider + LoggingHandler)
# 5. OTel instrumentation for FastAPI, httpx, SQLAlchemy, etc.
# 6. Correlation between structlog events and OTel spans

from opentelemetry import trace
from opentelemetry.sdk.trace import TracerProvider
from opentelemetry.sdk.trace.export import BatchSpanProcessor
from opentelemetry.exporter.otlp.proto.http.trace_exporter import OTLPSpanExporter
import structlog

# ... 30-50 lines of boilerplate to wire everything together
```

With this approach, structlog handles log formatting and the OTel SDK handles tracing. You get maximum control but must manage the integration between two systems. structlog events are logs; OTel spans are traces. Correlating them requires manual trace/span ID injection into structlog's context.

#### Logfire (integrated)

```python
import logfire

logfire.configure(service_name="my-service")

# Done. Logging and tracing are unified.
# logfire.info() creates spans. logfire.span() creates spans.
# FastAPI, httpx, SQLAlchemy instrumentation is one line each.
```

Logfire unifies logs and traces into a single concept (everything is a span). This eliminates the impedance mismatch between "structured log records" and "OTel spans" that exists in the structlog + OTel approach.

**When structlog + OTel is better**:
- You need maximum control over log output format (structlog's processor pipeline is more composable than Logfire's logging API)
- You are not using OTel / do not need tracing
- You want zero dependency on a vendor's SDK, even an open-source one
- You have an existing structlog setup and just need to add an OTel exporter

**When Logfire is better**:
- You want logging + tracing + metrics in one SDK with minimal config
- You are in the Pydantic/FastAPI ecosystem
- You value developer ergonomics over maximum configurability
- You want auto-instrumentation for common libraries (FastAPI, httpx, SQLAlchemy, Redis, etc.)
- You are building AI/LLM applications with PydanticAI
- You want the Logfire cloud UI for querying and visualization (or plan to self-host Enterprise)

### Performance Characteristics

Logfire's performance profile is determined by the underlying OpenTelemetry SDK:

- **No-op mode**: When the SDK is not configured (no `logfire.configure()` call), Logfire methods become no-ops with negligible overhead via the `logfire-api` stub package. This is useful for libraries that include Logfire instrumentation but don't want to force the SDK on users.
- **Batch export**: OTel's `BatchSpanProcessor` batches spans and exports them asynchronously, so `logfire.info()` calls do not block on network I/O.
- **Sampling**: OTel head-based and tail-based sampling can reduce span volume in production. Logfire respects standard OTel sampling configuration.
- **Serialization overhead**: Logfire serializes Python objects (Pydantic models, dicts, etc.) to JSON for span attributes. For hot paths with complex objects, this is the main cost. It is comparable to structlog's `JSONRenderer` overhead.
- **Compared to structlog**: Pure structlog (without OTel) will be faster for simple log-to-stdout scenarios because it does not create OTel spans or manage trace context. The difference is on the order of microseconds per log call and unlikely to matter unless you are logging at extreme volumes (>100K events/sec).

For most FastAPI applications, the performance difference between Logfire and structlog is immaterial. The network I/O, database queries, and business logic dominate latency by orders of magnitude.

### AI-Agent Readability and LLM Observability

Logfire has specific features relevant to AI-agent-friendly output:

**For Claude Code reading logs**: When using Logfire with `send_to_logfire=False` and a local backend (or just console output), the underlying OTel data is structured JSON with consistent schemas. The span attributes (keyword arguments to `logfire.info()`, etc.) are flat key-value pairs -- exactly the format recommended in the AI-Agent Readability section above. If you are piping logs to stdout for Claude Code to read, Logfire's output meets all the criteria: semantic event names, flat attributes, correlation IDs (trace_id, span_id), ISO timestamps.

**For LLM application observability**: Logfire has first-class PydanticAI integration via `logfire.instrument_pydantic_ai()`. This automatically captures:
- Ordered list of system/user/assistant messages per LLM call
- Tool calls (name, arguments, structured return value)
- Model metadata: latency, input/output tokens, total cost
- Token usage aggregation across nested spans (shown with a sum symbol in the UI)

The Logfire cloud UI includes dedicated LLM panels that display these metrics inline with traces. Without the cloud UI, this data is still captured as OTel span attributes and can be queried from any OTel backend -- but you lose the purpose-built visualization.

### Pricing (as of January 2026)

| Plan | Cost | Included | Limits |
|------|------|----------|--------|
| Personal | Free | 10M spans/logs per month | 1 seat, 3 projects |
| Team | $49/month | 10M spans/logs per month | 5 seats, 5 projects, 10 project guests |
| Growth | $249/month | 10M spans/logs per month | Unlimited seats and projects, priority support |
| Enterprise | Custom | Self-hosted option, HIPAA BAA, custom DPA | Contact sales |

Overage on all paid plans: $2 per million additional spans. Students, non-profits, and open-source maintainers can request discounts.

The free tier is genuinely usable for development and small projects. 10M spans/month is substantial.

### Project Maturity and Status (as of February 2026)

- **SDK**: Open source (MIT), actively maintained, ~149 releases, 71 contributors. SDKs exist for Python, TypeScript/JavaScript, and Rust.
- **Platform**: Proprietary, closed-source backend. Available as managed cloud or self-hosted Enterprise.
- **Database**: Recently migrated from TimescaleDB to "Fusionfire," a custom database built on Apache DataFusion. This brought performance improvements for most query patterns.
- **Backing**: Pydantic (the company) raised a Series A. Logfire is their commercial product, alongside Pydantic (the library) and PydanticAI.
- **Community**: ~3,600 GitHub stars, ~250K weekly PyPI downloads (including logfire-api). Growing but still much smaller than structlog (~3.7M weekly) or Loguru (~13.5M weekly).
- **Ecosystem integration**: 100+ dependent packages on PyPI. Native integrations with FastAPI, Django, Flask, Starlette, httpx, SQLAlchemy, Redis, Celery, PydanticAI, and more.
- **Risk assessment**: The SDK is MIT and produces standard OTel data, so vendor lock-in risk is low. If Logfire-the-company disappeared, the SDK would still work with any OTel backend. The main risk is that the cloud platform's UI features (which are the strongest selling point) would be lost.

### Practical Recommendation: Logfire vs structlog

**For the Crown's projects**, the recommendation depends on the scope of observability needed:

**If you want logging only** (structured JSON to stdout, no traces/spans, no cloud UI): Use structlog. It is leaner, more mature, and gives you maximum control over output format.

**If you want logging + tracing + observability** (especially with FastAPI and Pydantic): Use Logfire. The setup cost is dramatically lower than assembling structlog + OTel manually, and you get auto-instrumentation for free. Start with the free cloud tier (10M spans/month) for the SQL querying and live view, and if you later need to leave the cloud, set `send_to_logfire=False` and point at Jaeger or Grafana.

**If you want both**: Use structlog for local log formatting with `logfire.StructlogProcessor()` in the chain to also send events to Logfire/OTel. This gives you structlog's clean local JSON output plus Logfire's tracing and observability.

```python
# The "best of both worlds" pattern
import structlog
import logfire

logfire.configure(service_name="my-service")

structlog.configure(
    processors=[
        structlog.contextvars.merge_contextvars,
        structlog.processors.add_log_level,
        structlog.processors.TimeStamper(fmt="iso"),
        logfire.StructlogProcessor(),                    # send to OTel
        structlog.processors.JSONRenderer(),             # local JSON output
    ],
    logger_factory=structlog.PrintLoggerFactory(),
    cache_logger_on_first_use=True,
)
```

---

## Sources & Further Reading

### Documentation
- [structlog official docs (v25.5.0)](https://www.structlog.org/)
- [structlog ContextVars](https://www.structlog.org/en/latest/contextvars.html)
- [structlog Performance](https://www.structlog.org/en/stable/performance.html)
- [Loguru GitHub](https://github.com/Delgan/loguru)
- [python-json-logger (nhairs fork)](https://github.com/nhairs/python-json-logger)
- [Pydantic Logfire docs](https://logfire.pydantic.dev/docs/)
- [Pydantic Logfire GitHub (SDK)](https://github.com/pydantic/logfire)
- [Pydantic Logfire API reference](https://logfire.pydantic.dev/docs/reference/api/logfire/)
- [Logfire concepts: spans, traces, metrics, logs](https://logfire.pydantic.dev/docs/concepts/)

### FastAPI Integration Guides
- [Integrating FastAPI with Structlog (wazaari.dev)](https://wazaari.dev/blog/fastapi-structlog-integration)
- [Setting Up Structured Logging in FastAPI with structlog (ouassim.tech)](https://ouassim.tech/notes/setting-up-structured-logging-in-fastapi-with-structlog/)
- [FastAPI + Uvicorn + Structlog + Datadog gist](https://gist.github.com/nymous/f138c7f06062b7c43c060bf03759c29e)
- [Structured logging using structlog and FastAPI (angelospanag.me)](https://www.angelospanag.me/blog/structured-logging-using-structlog-and-fastapi)
- [Enterprise FastAPI Microservices Logging 2025](https://blog.devops.dev/building-enterprise-python-microservices-with-fastapi-in-2025-4-10-logging-and-exception-5b6f897d9dc2)

### GCP Integration
- [structlog-gcp GitHub](https://github.com/multani/structlog-gcp)
- [Google Cloud Structured Logging docs](https://cloud.google.com/logging/docs/structured-logging)
- [From Chaos to Clarity: Structured Logging on GCP](https://www.waltlabs.io/blog/structured-logging-in-python-on-gcp)
- [google-cloud-logging Python v3.0.0](https://medium.com/google-cloud/introducing-google-cloud-logging-python-v3-0-0-4c548663bab4)

### Comparisons and Overviews
- [Logging in Python: Top 6 Libraries (Better Stack)](https://betterstack.com/community/guides/logging/best-python-logging-libraries/)
- [structlog vs loguru vs python-json-logger (pip trends)](https://piptrends.com/compare/structlog-vs-loguru-vs-python-json-logger)
- [Python Logging: Basic, Better, and Best (matthewstrawbridge.com)](https://www.matthewstrawbridge.com/content/2024/python-logging-basic-better-best/)
- [Structlog ContextVars: Python Async Logging 2026](https://johal.in/structlog-contextvars-python-async-logging-2026/)

### Logfire-Specific
- [Logfire: Why Logfire / what sets it apart](https://logfire.pydantic.dev/docs/why/)
- [Logfire: Alternative backends (using without cloud)](https://logfire.pydantic.dev/docs/how-to-guides/alternative-backends/)
- [Logfire: Alternative clients (non-Logfire SDKs)](https://logfire.pydantic.dev/docs/how-to-guides/alternative-clients/)
- [Logfire: OTel Collector setup](https://logfire.pydantic.dev/docs/how-to-guides/otel-collector/otel-collector-overview/)
- [Logfire: Self-hosted overview](https://logfire.pydantic.dev/docs/reference/self-hosted/overview/)
- [Logfire: Self-hosted Helm chart](https://github.com/pydantic/logfire-helm-chart)
- [Logfire: FastAPI integration](https://logfire.pydantic.dev/docs/integrations/web-frameworks/fastapi/)
- [Logfire: stdlib logging integration](https://logfire.pydantic.dev/docs/integrations/logging/)
- [Logfire: structlog integration](https://logfire.pydantic.dev/docs/integrations/structlog/)
- [Logfire: Loguru integration](https://logfire.pydantic.dev/docs/integrations/loguru/)
- [Logfire: Pydantic validation telemetry](https://logfire.pydantic.dev/docs/integrations/pydantic/)
- [Logfire: LLM panels](https://logfire.pydantic.dev/docs/guides/web-ui/llm-panels/)
- [Logfire: Pricing](https://pydantic.dev/pricing)
- [Logfire: Pricing change announcement (Jan 2026)](https://pydantic.dev/articles/logfire-pricing-change)
- [Logfire: Database migration to Fusionfire](https://github.com/pydantic/logfire/issues/408)
- [Observability with Logfire and OTel Collector (Pydantic blog)](https://pydantic.dev/articles/logfire-opentelemetry-collector)
- [Why Pydantic is building an observability platform](https://pydantic.dev/articles/why-logfire)
- [Logfire architecture (DeepWiki)](https://deepwiki.com/pydantic/logfire)

### AI/LLM Observability
- [Langfuse LLM Observability](https://langfuse.com/docs/observability/overview)
- [Logfire: AI Observability Platform](https://pydantic.dev/logfire)
- [Top 9 LLM Observability Tools 2025 (Logz.io)](https://logz.io/blog/top-llm-observability-tools/)
- [PydanticAI + Logfire integration](https://ai.pydantic.dev/logfire/)

## Open Questions

1. **structlog + Starlette ContextVar isolation**: The known issue where ContextVars set in sync middleware are not visible in async route handlers (and vice versa) in FastAPI/Starlette hybrid apps needs testing with the specific deployment pattern (Cloud Run + uvicorn workers). The workaround of using pure-async middleware may be sufficient.

2. **msgspec vs orjson for structlog serialization**: msgspec benchmarks faster (up to 9x over stdlib vs orjson's 4-6x), but orjson has broader adoption. Worth benchmarking in the actual application to see if the difference is material at the expected log volume.

3. **Log volume and cost on GCP**: Structured JSON logs are larger than plain text. At scale, this affects Cloud Logging ingestion costs. Worth investigating log sampling or filtering strategies for high-volume debug logs.

4. ~~**Logfire maturity**: Pydantic Logfire is relatively new (2024-2025). Its long-term viability and pricing model are worth monitoring if considering it for LLM observability alongside structlog.~~ **Resolved 2026-02-12**: Logfire has stabilized with clear pricing (free tier at 10M spans/month, Team at $49/month), Series A backing, and 149+ releases. The SDK is MIT-licensed with standard OTel output, so vendor lock-in risk is low. See the Deep Dive section above.

5. **Claude Code log consumption patterns**: No formal documentation exists on how Claude Code specifically parses log output. The recommendations in this document are based on general LLM parsing characteristics (preference for structured JSON, flat schemas, semantic keys). As Anthropic publishes more guidance, these recommendations should be revisited.

6. **Logfire + GCP integration**: How well does Logfire's OTel output integrate with Google Cloud Logging and Cloud Trace? Can you dual-export to both Logfire cloud and GCP's native OTel endpoints? The OTel Collector can fan out to multiple backends, but the specific GCP configuration with Logfire has not been tested.

7. **Logfire Fusionfire database stability**: The recent migration from TimescaleDB to Fusionfire (custom, built on Apache DataFusion) may introduce edge cases or query compatibility issues. Worth monitoring community feedback on the GitHub issues tracker.

8. **Logfire console/stdout output format**: When using `send_to_logfire=False` with no OTel backend, what exactly does Logfire print to stdout? The OTel SDK's default console exporter produces verbose output. For local development where Claude Code reads stdout, the format and readability of Logfire's default console output needs testing against structlog's `ConsoleRenderer`.

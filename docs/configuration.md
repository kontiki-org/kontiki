# Kontiki configuration reference

**Brokers**: the reference broker is **LavinMQ ≥ 2.11**. **RabbitMQ ≥ 4.3** runs the same queue declarations. Local start: `make run-amqp` (LavinMQ), or `make run-amqp BROKER=rabbitmq`.

Framework options live under the **`kontiki`** key. Logging uses a top-level
**`logging`** block (Python dictConfig + Kontiki extensions). Facts shown in
the registry (KontikiTUI Configuration pane) live under a top-level **`public`**
mapping. Use your own top-level keys (e.g. `app`) for settings that must stay
in the process.

An example file with every option is in [kontiki-config.example.yaml](kontiki-config.example.yaml).

At setup, before delegates start, Kontiki validates the `kontiki` mapping.
A key that is not listed below, a wrong type, or a forbidden combination stops
the process. The merged file is left as loaded. `get_kontiki_parameter` reads
that mapping. The validated object, with defaults filled in, is
`container.kontiki`.

`logging` stays a Python dictConfig block. `public` is exported as written.
Neither is part of the `kontiki` model.

### Service model

A service may declare a Pydantic model on the class. The attribute is
inherited. Each field name is a top-level key of the merged file (`app`,
`public`, …). Only those keys are validated. A misspelled top-level name is
left untouched. Inside a field, `extra="forbid"` and `strict=True` on that
model reject unknown keys and wrong types.

Without `config_model`, `container.settings` is `None`. With it, setup assigns
the validated instance to `container.settings` and stops before delegates if
validation fails. Defaults stay on that object.

```python
class AppConfig(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    token: str
    poll_interval: int = 30

class PublicFacts(BaseModel):
    model_config = ConfigDict(extra="forbid", strict=True)
    environment: str

class ServiceConfig(BaseModel):
    app: AppConfig
    public: PublicFacts | None = None

class MyService:
    config_model = ServiceConfig
```

```python
class MyDelegate(ServiceDelegate):
    async def setup(self):
        self.token = self.container.settings.app.token
```

---

## `kontiki.service_name`

| Key | Default | Description |
|-----|---------|-------------|
| `kontiki.service_name` | *(unset)* | Logical service identity for RPC queues and the registry. When unset: class `name` attribute, else the Python class name. |

---

## `kontiki.peers`

Map of peer keys to logical service names for `RpcProxy(..., peer="…")` and
`messenger.open_session(peer="…")`.

| Key | Default | Description |
|-----|---------|-------------|
| `kontiki.peers.<peer>` | *(required if used)* | Target `service_name` for that peer. Missing or empty → fail fast when resolved. |

Example:

```yaml
kontiki:
  peers:
    alert_engine: alert-engine-earth
```

```python
RpcProxy(messenger, peer="alert_engine")
await messenger.open_session(peer="alert_engine")
```

Prefer `peer` for deployment-specific identities; keep a literal `service_name`
for fixed platform targets.

---

## `kontiki.amqp`

| Key | Default | Description |
|-----|---------|-------------|
| `kontiki.amqp.url` | `amqp://guest:guest@localhost/` | AMQP connection URL. Ignored when `amqp.disable` is `true`; may be omitted in that deployment. |
| `kontiki.amqp.disable` | `false` | When `true`, the process does not connect to the broker: no queues, no registry, no heartbeat. `@http` and `@task` still run. Declared `@rpc` / `@on_event` are not consumed; their `use_config` keys are not resolved. `publish` / `call` raise `AmqpDisconnectedError`. Implies registration off without setting `registration.disable`. Distinct from `amqp.required: false`. |
| `kontiki.amqp.required` | `true` | `true`: fail-fast at start if the broker is unreachable. `false`: the local work (`@task`, `@http`) does not need AMQP and must run even if the broker is down; registry and exception reporting connect when it is up. Distinct from `kontiki.registration.disable` and from `amqp.disable`. |
| `kontiki.amqp.rpc.timeout` | `10` | RPC call timeout in seconds. |
| `kontiki.amqp.serialization` | *(removed)* | Removed in V2.0. JSON is now the only supported AMQP message format. Object reconstruction uses type hints on handler parameters and the optional `response_model=` on `messenger.call()`. |
| `kontiki.amqp.max_pending_messages` | `10` | Consumer prefetch (QoS): max unacknowledged messages per consumer. Limits how many messages a single instance can hold before acknowledging; useful for load balancing and backpressure. |
| `kontiki.amqp.max_attempts` | `3` | Competing `@on_event` queues only. A failed delivery is requeued, then retried after a delay (1 s, capped at 30 s). After this many attempts the message stays in `{service}.{event}.failed`. Per-handler override: `@on_event(..., max_attempts=N)`. `broadcast` and `in_session` drop on the first failure. Minimum 1. |
| `kontiki.amqp.tls` | `{}` | Optional TLS. See below. |

`amqp.disable: true` is for a deployment with no broker — for example the
same notifier binary used as an external sentinel. `disable: true` alone is
enough. Startup fails when the configuration also contains `required: true`,
or `registration.disable: false`.

`amqp.required: false` is for work that does not use the bus and must still run
if the broker is down — typically a periodic `@task` such as a database dump.
When the broker is reachable, the process still registers and reports exceptions
to the registry (TUI / Monitor). `registration.disable: true` never registers.
If both are set, disable wins (no registry client). There is no local buffer:
`publish` / `call` raise while disconnected. Losing the broker after start does
not stop the process.

A queue that already exists is redeclared only when its arguments match. Delete
`{service}.{event}.queue` before starting when they differ. Messages still in
that queue are lost. `broadcast` and `in_session` queues are unchanged.

On RabbitMQ the competing queue is a quorum queue, so a classic queue of the
same name must be deleted before the service starts. LavinMQ keeps the same
arguments and serves a standard durable queue: `x-queue-type: quorum` is
ignored, and so are `x-delayed-retry-type` and `x-dead-letter-strategy`.

### `kontiki.amqp.tls`

| Key | Required | Description |
|-----|----------|-------------|
| `enabled` | yes | `true` to enable TLS. |
| `ca_cert` | yes | Path to CA certificate file. |
| `client_cert` | no | Path to client certificate. |
| `client_key` | no | Path to client private key. |

If `enabled` is `false` or missing, or if `amqp.tls` is not a dict, no TLS context is created.

---

## `kontiki.shutdown`

| Key | Default | Description |
|-----|---------|-------------|
| `kontiki.shutdown.grace_seconds` | `25` | Maximum time (seconds) to drain in-flight HTTP handlers, AMQP RPC/event handlers, and the current `@task` iteration before force-close on shutdown. |

---

## `kontiki.registration`

Used when the service registers with a Kontiki registry.

| Key | Default | Description |
|-----|---------|-------------|
| `kontiki.registration.disable` | `False` | Set to `true` to disable registration (never join the registry). Distinct from `kontiki.amqp.required: false`, which still registers once the broker is reachable. `amqp.disable: true` turns registration off without this key; writing `disable: false` beside it fails startup. |
| `kontiki.registration.delay` | `2` | Delay in seconds before sending the first registration. |
| `kontiki.registration.group` | `business` | Free-form label for UI filters (any string). Blank / whitespace is normalized to `business`. Common conventions: `business`, `platform`. Not a closed set. |
| `kontiki.registration.report_uncaught_exceptions` | `True` | When `true`, uncaught exceptions in RPC, unmapped HTTP, `@on_event`, and `@task` entrypoints are reported to the registry (same path as `publish_exception`). Mapped HTTP, aiohttp `HTTPException`, valid `rpc_error` / `@rpc(errors=)` mapped raises are not uncaught. An undeclared `rpc_error` code under a declared `errors=` list is reported. Set to `false` to opt out. |

---

## `kontiki.heartbeat`

| Key | Default | Description |
|-----|---------|-------------|
| `kontiki.heartbeat.interval` | `60` | Interval in seconds between heartbeats sent to the registry. |

---

## `kontiki.http`

For services that expose HTTP entrypoints (`@http`).

| Key | Default | Description |
|-----|---------|-------------|
| `kontiki.http.disable` | `false` | When `true`, declared `@http` routes are not served. The process does not bind, and route paths read from configuration are not resolved. Address, port, and documentation are ignored. Other entrypoints still run. |
| `kontiki.http.address` | `0.0.0.0` | Bind address. Ignored when `disable` is true. |
| `kontiki.http.port` | `8080` | Bind port. Ignored when `disable` is true. |
| `kontiki.http.documentation.enabled` | `true` | Whether to register OpenAPI / Swagger endpoints. |
| `kontiki.http.documentation.path_template` | `/api/{version}/docs` | URL path template for docs; `{version}` is replaced by the endpoint version. |
| `kontiki.http.documentation.title` | service name | Title used in OpenAPI. |
| `kontiki.http.documentation.description` | `API documentation for <service name>` | Description used in OpenAPI. |

---

## `public` (top-level)

Mapping of operational facts exported at registration. When `public` is a
non-empty mapping, it is sent as `config` on `get_services` metadata and on
`registry.instance.registered`. Absent, empty, or not a mapping: no `config`
field. `kontiki`, `logging`, and other top-level keys are never exported.
A nested key named `public` (for example `app.public`) is not exported.

Read values with `get_parameter(config, "public.poll_interval")` like any
other application key. To check the mapping at startup, declare `public` on
the service `config_model`. Without that field, the mapping is not validated.

```yaml
public:
  environment: earth
  poll_interval: 30
  flags:
    new_feed: true

app:
  smtp:
    token: "…"
```

---

## `logging` (top-level)

Python [`dictConfig`](https://docs.python.org/3/library/logging.config.html)
schema. Kontiki strips its own keys (`directory`), then injects filters and
missing defaults before `dictConfig` runs.

| Key | Default | Description |
|-----|---------|-------------|
| `logging.directory` | *(unset)* | **Recommended** for file logs. When set, every `FileHandler` subclass gets `{directory}/{service_name}-{short_instance_id}.log` (12-hex prefix of the instance UUID). Omit `handlers.*.filename`; an explicit `filename` is ignored (warning). The directory is created if needed. Empty or non-string → fail fast. Without `directory`, explicit `filename` is kept (legacy). |
| `logging.version` | `1` (injected if omitted) | dictConfig version. |
| `logging.disable_existing_loggers` | `true` (injected if omitted) | Explicit `false` is preserved. |
| `logging.formatters` | default formatter if omitted | If omitted, Kontiki injects `default` and assigns it to handlers that have no `formatter`. Custom formatters are left as written. |
| `logging.loggers.kontiki` | `{level: INFO, propagate: true}` if omitted | Keeps framework logs visible when `disable_existing_loggers` is true. |
| `logging.handlers` / `root` | see [example](kontiki-config.example.yaml) | Standard dictConfig. `directory` alone does not create a file handler — declare `FileHandler` / `RotatingFileHandler` / … yourself. |

**Always injected** (not YAML keys):

- Filter `kontiki_flow_id` on every handler — `%(flow_id)s` is `[flow=…]` or `[no flow]`.
- Filter `kontiki_service_identity` on every handler — `%(service_name)s` and `%(short_instance_id)s` on every record. The default line uses `short_instance_id` only; the service name stays in the **filename** (and registry / TUI).

Default line when `formatters` is omitted:

```text
%(asctime)s - %(short_instance_id)s - %(levelname)s - %(flow_id)-19s - %(message)s
```

Unsafe characters in `service_name` become `_` in the file path.

See [advanced-features.md](advanced-features.md) (`logging.directory`, `flow_id`).

---

## Registry server only

The **Kontiki registry** service uses the same `kontiki.*` keys where relevant (e.g. `kontiki.amqp`, `kontiki.http`). It validates `activity_tracker` at setup: an unknown key or a wrong type stops the process. The tracker reads that validated object. Fields:

- **`activity_tracker.ttl_minutes`** (default: `0`), **`activity_tracker.ttl_hours`** (default: `24 * 7`): retention of the registry's activity records (event timeline, contexts, exception records).
- **`activity_tracker.disable`** (default: `false`): disable activity tracking. No tracking queue is declared; published events, contexts, and exceptions are dropped by the broker, and `registry.exception.recorded` is no longer published.
- **`activity_tracker.cleanup_interval_seconds`** (default: `3600`): cleanup interval.

See the registry example config and source if you run the registry yourself.

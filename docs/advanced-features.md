# Advanced features

Kontiki’s surface looks small: `@http`, `@rpc`, `@on_event`, `@task`.
Most of the leverage sits one layer deeper. This page groups some of the **advanced
features** that are easy to miss and worth knowing early.


## Mental model

| Need | Reach for |
|------|-----------|
| Sync API | `@http` / `@rpc` |
| RPC ack now, long work on **same** instance | `@rpc` + `yield` (then continue in the handler) |
| Async reaction | `@on_event` |
| Time-driven work | `@task` |
| Local `@task` that must run even if the broker is down | `kontiki.amqp.required: false` |
| Same binary with no broker in that deployment | `kontiki.amqp.disable: true` |
| Fleet health | registry + `degraded_on` |
| Orchestrator liveness | `GET /live/{service_name}` |
| Live instance ids for a client loop | `list_instances` / `GET /instances/{service_name}` |
| RPC to one process | `call(..., instance_id=)` / `RpcProxy(..., instance_id=)` |
| Filter services by kind in KontikiTUI | `kontiki.registration.group` |
| Crash visibility | let exceptions propagate |
| Expected RPC failures | `@rpc(errors=…)` / `rpc_error` + `RpcClientError.code` |
| Retry a competing event, then keep it | `kontiki.amqp.max_attempts` (default 3) |
| List, replay, or drop a retained message | `list_failed_messages` / `replay_failed_messages` / `drop_failed_messages` |
| Cross-service debug | `flow_id` → filter in KontikiTUI Logs |
| Predictable per-instance log files (TUI / replicas) | `logging.directory` (recommended) |
| Route by business field | encode it in `event_type` |
| Env-specific event names | `@on_event(..., use_config=True)` |
| One handler, several exact types | `@on_event([...])` or config list |
| Same binary, distinct RPC / registry identity | `kontiki.service_name` |
| RPC / session peer from deployment config | `RpcProxy(..., peer="…")` / `open_session(peer="…")` → `kontiki.peers` |
| Reply to the instance that sent the session event | `get_session()` inside `@on_event(..., in_session=True)` |
| Tests on the bus | `kontiki.testing` |
| Consistent logs / shared defaults | multi `--config` merge + `logging.directory` |
| Uniform process entrypoint | `kontiki.runner.cli.run` |
| Call Kontiki from FastAPI / etc. | standalone `Messenger` |

---

## Fleet & health

### Service registry & heartbeats

**When:** You want a live picture of the fleet — which instances exist, and
whether each is `active`, `degraded`, or `down`.

Run the **registry** as its own Kontiki service. Every other service then
**registers and heartbeats automatically** (unless registration is disabled).
Miss enough heartbeats → the registry marks the instance `down`. No
application code required for the happy path.

Day to day you browse that picture in **[KontikiTUI](https://github.com/kontiki-org/kontiki-tui)**
(services, registry events / exceptions, log tails) or via orchestrator probes —
not from business code. RPC queries on the registry exist for tooling, but most
services never call them.

#### `GET /live/{service_name}`

**When:** Docker Compose / Kubernetes (or any orchestrator) needs a readiness /
liveness URL for a service that may be bus-only (no useful HTTP of its own).

The registry exposes:

```http
GET /live/{service_name}
```

- **200** — at least one instance of that name is `active` or `degraded` (recent
  heartbeat)
- **503** — none alive

Prefer this over probing each worker’s own HTTP port. When `{service_name}` is
the registry itself, **200** means the registry HTTP server is up (no
self-registration required).

**Gotcha:** With `kontiki.amqp.required: false`, `@task` and local HTTP can run
while `/live/{service}` is still **503** (broker down, or the registry has not
seen a heartbeat yet). Orchestrator liveness for those processes is the PID
(systemd / container), not the registry probe.

#### `list_instances` / `GET /instances/{service_name}`

**When:** A client has work for **every live replica** of a name (drain,
reconfigure, sticky follow-up). The registry returns ids; the client loops
with `call(..., instance_id=)` and handles per-call errors. There is no
`call_all`.

```text
list_instances(service_name)  →  [instance_id, …]
GET /instances/{service_name}  →  200  [instance_id, …]
```

Sorted lexicographically. Live = `active` or `degraded` (same predicate as
`/live` for **other** services). `down` is omitted. Unknown name, blank name,
or no live instance → `[]` (HTTP **200**, not 503). The registry's own name is
**not** special-cased: `list_instances("ServiceRegistry")` is `[]` unless the
registry registered itself, even though `GET /live/ServiceRegistry` is 200.

`get_services` remains the rich fleet view (status, heartbeat, metadata).

```python
from kontiki.messaging import Messenger, RpcTimeoutError
from kontiki.registry.client.proxy import ServiceRegistryProxy

ids = await ServiceRegistryProxy(messenger).list_instances("worker-service")
for instance_id in ids:
    try:
        await messenger.call("worker-service", "reload", instance_id=instance_id)
    except RpcTimeoutError:
        pass
```

#### `kontiki.registration.group`

**When:** KontikiTUI should show one kind of service at a time (workloads, mesh,
batch, a team, …) without inventing a second registry.

```yaml
kontiki:
  registration:
    group: platform   # default: business; any string
```

`group` is a free-form label, not a closed set. `business` and `platform` are
conventions, not the only values. Blank → `business`. KontikiTUI filters on this
field; registry RPC and `/live/...` still see the **full** fleet — group is a
view, not a visibility wall. Exception reporting is the same for every group
(`report_uncaught_exceptions`, `publish_exception`, TUI / Monitor).

**Gotcha:** The bus keeps working without a registry. What you lose is fleet
visibility (and anything built on it: degraded signals, live probes,
exception aggregation).

---

### `degraded_on` — health from business logic

**When:** A dependency is failing repeatedly (SMTP, Telegram API, upstream HTTP)
and you want the instance marked degraded in the registry — ideally with a short
**reason** for alerting.

```python
from kontiki.registry import degraded_on

class EmailNotifierService:
    ...

    @degraded_on
    def is_degraded(self):
        # Legacy: return True / False
        # Prefer: (True, reason) so registry.instance.status_changed carries it
        if self.delegate.smtp_failing():
            return True, "smtp unreachable"
        return False
```

Heartbeats carry that signal. On transition to `degraded`,
`registry.instance.status_changed` includes optional `reason` (not stored on
`get_services` — alerting is event-driven). KontikiTUI (or an alerting pipeline
on those status events) can react without scraping logs.

**Gotcha:** `degraded_on` reports health — it does not retry or fix the dependency.
Returning plain `True` still works; `reason` is then `null` on the event.

---

### Uncaught exceptions → registry

**When:** You want failures on HTTP / RPC / events / tasks to be visible fleet-wide without
hand-rolling error publishers.

Kontiki reports uncaught exceptions to the registry on the same path as
`publish_exception(exception)`. The record is an **ops index**: which error, on
which service / instance, at which entrypoint, operation, and `flow_id`. It is
not a debugger and not a hop in `get_events`.

Uncaught `except` on `@rpc`, unmapped `@http`, `@on_event`, and `@task` report
and log with a traceback (`exc_info`). The stack is in the instance log with
`[flow=…]`; the registry record does not carry a traceback.

Not reported: mapped HTTP (`errors=` / `http_error_handlers`), aiohttp
`HTTPException` (controlled HTTP response), a **returned** or **yielded**
`rpc_error` whose code is allowed, and an RPC `raise` mapped by
`@rpc(errors=…)`. An undeclared `rpc_error` code when `errors=` is a list is
reported as a contract violation. An unlisted `raise` in an RPC handler is
uncaught — including after a `yield` that already sent the RPC reply (the
caller keeps the first reply).

`entrypoint`, `operation`, and `flow_id` come from the handler scope.
`publish_exception` takes only the exception and stamps the same way. Outside a
handler, those three fields are `null`. Setup failures are not recorded (log and
process exit).

`get_exceptions`, `get_filtered_exceptions`, and `GET /exceptions` expose the
record as-is. Filter by exact equality on a top-level field (`entrypoint`,
`operation`, `flow_id`, …).

`registry.exception.recorded` copies the same keys on the bus (Monitor
subscribes). The crashing flow is `flow_id` in the body; the AMQP header is the
Registry's own flow. That event is not stored in `get_events` / Flows.

```python
# Prefer: let unexpected errors propagate
@on_event("telegram.alerting.notification.requested")
async def on_notification_requested(self, payload):
    await self.delegate.send_notification_telegram(payload)
```

Opt out with `kontiki.registration.report_uncaught_exceptions: false`.

**Gotcha:** Catching everything and only logging locally hides the failure from
the registry and from any alerting built on top of it.

---

## Controlled failures

### Declared RPC client errors — `@rpc(errors=…)` and `rpc_error`

**When:** The caller did something wrong or hit a business rule (bad input,
not found, conflict). You want a **controlled** failure the client can branch
on — not an uncaught exception / `INTERNAL_ERROR` — and a catalogue of possible
`RpcClientError.code` values on the Registry.

**Server** — put a `code` on each domain exception class, list the types on the
decorator, and raise (or return `rpc_error` with the same code):

```python
from kontiki.messaging import rpc, rpc_error

class ItemNotFound(Exception):
    code = "NOT_FOUND"

class UserInactive(Exception):
    code = "USER_INACTIVE"

@rpc(errors=[ItemNotFound, UserInactive])
async def get_user(self, user_id):
    user = await self.delegate.find(user_id)
    if user is None:
        raise ItemNotFound(f"No user {user_id}")
    if not user.active:
        return rpc_error("USER_INACTIVE", "User is inactive")
    return user
```

`raise` of a listed type (or a subclass of a listed type; closest listed MRO
wins) becomes `RpcClientError` with that class `code` and `str(exception)`.
It is not reported as uncaught. `rpc_error` stays equivalent when the code is
in the list (or is framework `INVALID_ARGUMENT`). Omit `errors=` to keep the
legacy path: every `raise` is a server error, and `rpc_error` is ungated.
`errors=[]` means no business client codes: listed raises never map, and a
business `rpc_error` is a contract violation.

Declared classes are checked when the decorator runs: each entry must be an
`Exception` subclass with a non-empty string `code` (inherited OK), codes must
be unique in the list, and must not use reserved framework codes
(`INVALID_ARGUMENT`, `INTERNAL_ERROR`, `RPC_TIMEOUT`). Otherwise the service
module fails to load.

Registration exports `"errors": ["NOT_FOUND", …]` in declaration order
(`[]` when empty; key absent when `errors=` is omitted). Consumers union that
list with framework client code `INVALID_ARGUMENT`.

**Client** — catch `RpcClientError` and switch on `e.code`:

```python
from kontiki.messaging import RpcClientError, RpcServerError, RpcProxy

users = RpcProxy(messenger, service_name="user-service")

try:
    user = await users.get_user(user_id)
except RpcClientError as e:
    if e.code == "NOT_FOUND":
        return None  # or 404 in an HTTP gateway
    if e.code == "USER_INACTIVE":
        raise PermissionError(e.message)
    raise  # unknown client code — fail closed
except RpcServerError as e:
    # Unexpected: bug, dependency down, or undeclared rpc_error under a gate
    # → e.code often INTERNAL_ERROR. Logged/reported server-side; retry or 502
    raise
```

| Path | How | Client sees | Registry uncaught? |
|------|-----|-------------|--------------------|
| Listed `raise` / allowed `rpc_error` | `@rpc(errors=[…])` | `RpcClientError` + `e.code` | No |
| Typed-arg validation | bad annotated kwargs | `RpcClientError` / `INVALID_ARGUMENT` | No |
| Undeclared `rpc_error` with `errors=` list | gate | `RpcServerError` / `INTERNAL_ERROR` | Yes (if enabled) |
| Unexpected bug / unlisted `raise` | `raise …` | `RpcServerError` / `INTERNAL_ERROR` | Yes (if enabled) |

**Gotcha:** Raising a domain exception that is not in **this** method’s
`errors=` list is still a **server** error — mapping is per entrypoint, not
global. Re-raising an `RpcClientError` from a nested call does not become a
client error for the outer RPC unless `RpcClientError` itself is listed.
`@http(errors=)` remains OpenAPI documentation beside `http_error_handlers`;
it is not the same contract as `@rpc(errors=)`.

### RPC `yield` — respond then continue on this instance

**When:** The caller needs a short admission reply (`ok`, `job_id`, validation
error), and the long work must run on **the same instance** that accepted the
RPC — without `asyncio.create_task` outside a handler, and without a competing
`@on_event` that may land on another replica.

**How:** In an `@rpc` method, **`yield`** the response once. Kontiki sends that
value as the RPC reply, then resumes the handler body. The continuation stays
in the same handler scope.

```python
class BadInput(Exception):
    code = "BAD_INPUT"

@rpc(errors=[BadInput])
async def push(self, source_uri, dest_url):
    if not source_uri:
        yield rpc_error("BAD_INPUT", "source_uri required")
        return
    job_id = new_id()
    yield {"ok": True, "job_id": job_id}
    await self.delegate.transfer(job_id, source_uri, dest_url)
```

| Path | Caller sees | Continuation |
|------|-------------|--------------|
| `yield` success value | That result | Runs after the reply |
| `yield rpc_error(...)` (allowed code) | `RpcClientError` | Skipped |
| listed `raise` before `yield` | `RpcClientError` | — |
| unlisted `raise` before `yield` | `RpcServerError` / `INTERNAL_ERROR` | — |
| `raise` after `yield` (listed or not) | Reply already sent | Stops; exception reported if enabled |
| Second `yield` | First value only | Treated as continuation failure |

**Gotcha:** The `yield` unblocks the caller; it does not free the event loop.
Blocking I/O or CPU after the yield should use `await asyncio.to_thread(...)`
(or async APIs). This mode is process-local stickiness, not a durable job
store and not horizontal dispatch — if any replica may run the work, use a
competing `@on_event`.

---

### Deployment identity — `kontiki.service_name` and peers

**When:** The same binary must run as several logical services on one mesh
(plans, regions, blast-radius splits) without cloning the codebase.

**Host** — set the identity in YAML (priority: config > class `name` > class name):

```yaml
kontiki:
  service_name: alert-engine-earth
```

RPC queues become `{service_name}.{method}`; the registry sees that name. Do
**not** use this for simple HA (keep the same name, multiple instances).

**Caller** — prefer a peer key over a hardcoded name so deploys stay config-only:

```yaml
kontiki:
  peers:
    alert_engine: alert-engine-earth
```

```python
alerts = RpcProxy(messenger, peer="alert_engine")  # → kontiki.peers.alert_engine
await alerts.compute(...)

session = await messenger.open_session(peer="alert_engine")
```

Use `RpcProxy(messenger, service_name="ServiceRegistry")` or
`open_session("ServiceRegistry")` for **fixed** platform targets. `peer` and
`service_name` are mutually exclusive; missing `kontiki.peers.<peer>` fails
fast when resolved. `instance_id=` on `RpcProxy` or `call` is independent of
that XOR (pin every method, or one call). Standalone messengers have no
container conf — bind a service messenger (or pass `service_name`) for `peer`.

**Gotcha:** Host override and caller peers must agree on the same logical name.
Changing either side requires a restart so queues / resolution pick up the value.

---

### HTTP error mapping

**When:** Domain exceptions should become stable HTTP status codes.

```python
class AlertEngineService:
    http_error_handlers = {
        ValidationError: (422, ValidationError.message),
        AuthError: (401, AuthError.message),
    }

    @http("/alerts", "POST", errors=[ValidationError, AuthError])
    async def post_alert(self, request):
        ...
```

**Gotcha:** Unmapped exceptions become 500 and are reported as uncaught
(see above). aiohttp `HTTPException` is a controlled response and is not
reported.

---

## Messaging

### Typed RPC and event contracts

**When:** You want inbound validation and a discoverable schema on the
registry (TUI, clients, agents) without a parallel YAML of contracts.

Annotate handler parameters. Kontiki validates with Pydantic `TypeAdapter`
before your code runs. The same hints feed registration `entrypoints`.

```python
from pydantic import BaseModel

class Job(BaseModel):
    name: str

@rpc
async def create_job(self, job: Job, dry_run: bool = False) -> Job:
    """Create a job from a typed payload."""
    ...

@on_event("job.created")
async def on_job_created(self, payload: Job):
    ...
```

- RPC validation failure → `RpcClientError` with `INVALID_ARGUMENT`.
- Event validation failure → message dropped (acked); not retried or kept in
  the failed queue.
- No annotation → no validation and no schema on that parameter.
- Registry export is automatic when a hint is present (`parameters`,
  `return`, `payload_schema`, optional `description` from the docstring).

Coercion follows Pydantic v2 lax defaults. Prefer models for rich payloads;
scalars and generics work the same path.

---

### Headers on the bus

**When:** You need request metadata (auth tokens, custom ids) alongside the
payload — without stuffing it into the body.

Outbound:

```python
await self.messenger.publish(
    "alert.normalized",
    alert,
    extra_headers={"tenant": "ops"},
)
await proxy.some_method(arg, extra_headers={"tenant": "ops"})
```

Inbound:

```python
@on_event("alert.normalized", include_headers=True)
async def on_alert(self, payload, _headers=None):
    tenant = (_headers or {}).get("tenant")
```

Same idea for `@rpc(..., include_headers=True)`.

**Gotcha:** Headers other than `flow_id` are **not** propagated automatically
across hops. Whatever custom metadata you need downstream must be passed again
on the next `publish` / `call`. `flow_id` is the exception — Kontiki propagates
it via ContextVar and the AMQP header `flow_id` (see below).

Kontiki already adds its own headers (`service_name`, `instance_id`,
`flow_id`, …). Do not confuse those with AMQP `correlation_id` (used for
RPC reply matching).

---

### Dynamic routing via `event_type`

**When:** The same logical message must reach **different services** depending on a
business field (channel, tenant, region…) — without a central switch/case in the
publisher.

Kontiki routes events by **routing key = `event_type`**. Put the discriminator
**in the event type string**; each consumer binds only the keys it owns.

```python
# Publisher — one loop, no if/elif on channel
for request in notification_requests:
    event_type = f"{request.channel}.alerting.notification.requested"
    await messenger.publish(event_type, request)

# email-notifier-service
@on_event("email.alerting.notification.requested")
async def on_email(self, payload):
    await self.delegate.send_email(payload)

# telegram-notifier-service
@on_event("telegram.alerting.notification.requested")
async def on_telegram(self, payload):
    await self.delegate.send_telegram(payload)
```

```mermaid
flowchart LR
  AE[alert-engine]
  AE -->|email.alerting…requested| Email[email-notifier]
  AE -->|telegram.alerting…requested| Tg[telegram-notifier]
```

Other shapes:

- `tenant.{id}.orders.created` — isolate noisy tenants
- `region.eu.inventory.updated` — geo-split consumers
- `priority.high.jobs.run` vs `priority.low.jobs.run` — separate worker pools

**Gotcha:** Agree on a naming convention (`{discriminator}.{domain}.{action}`) and
keep the set of discriminators bounded (or document how new ones are onboarded).
A typo in the prefix is a silent miss — no consumer, no error on publish.
This is routing, not filtering inside one handler: prefer distinct event types
over one event + `if payload.channel == ...`.

#### Several exact event types on one handler

**When:** One handler should react to a small set of related types (or the set
varies by environment) without wildcards or a shared catch-all queue.

```python
@on_event(["order.created", "order.updated"])
async def on_order_change(self, payload):
    ...

@on_event("app.events", use_config=True)
async def on_configured_events(self, payload):
    ...
```

```yaml
app:
  events:
    - order.created
    - order.updated
```

**Use case (list from config):** same image, several deployments — each YAML
lists only the types that pool should consume (e.g. orders vs billing). No
rebuild; pools do not compete on each other’s messages.

Pass a **list of exact type strings**, or resolve one from config (`use_config=True`
→ string or list). Kontiki declares **one durable queue and one TOPIC bind per
type**; options (`broadcast`, `in_session`, `max_attempts`, …) apply to every
type in the list.

**Gotcha:** Empty list → fail fast at startup. No TOPIC wildcards (`*`, `#`) and
no application-level regexp — only exact types. Two handlers on the **same**
`service_name` must not subscribe to the same type (they would compete on one
queue).

#### Event type from configuration (`use_config=True`)

**When:** The routing key must be environment-specific (prefix, tenant, stage)
without rebuilding the image — put it in YAML and resolve at bind time. The
resolved value may be a **single string** or a **list of strings** (see above).

```python
@on_event("app.events.order_created", use_config=True)
async def on_order_created(self, payload):
    ...
```

```yaml
# staging
app:
  events:
    order_created: staging.orders.created

# production
app:
  events:
    order_created: orders.created
```

The first argument is a **config path** (dot-separated), not the literal event
name. At startup Kontiki reads that path and binds the queue(s) to the resolved
value. Same pattern exists for `@http(..., use_config=True)` (path from config)
and config-driven `@task` intervals. `kontiki.http.disable: true` skips
`@http` path resolution.

**Gotcha:** Missing path → startup failure (`ConfigParameterError`). Publishers
must use the **same** resolved name(s) (share the key, or document the contract).
Changing the YAML value requires a **restart** so the queue is rebound.

---

### `flow_id` — correlate a path in logs

**When:** You need to follow one business flow across services without opening
every log file by hand.

**Origins:** Every handler (`@http`, `@task`, `@rpc`, `@on_event`) gets a
`flow_id` at entry. `@rpc` / `@on_event` reuse inbound header `flow_id`
when present, otherwise generate. `@http` and `@task` always generate (inbound
HTTP `flow_id` is ignored). `@http` responses expose the id in header
`flow_id`. `publish` / `call` propagate the current id. Exception
records in the registry carry the same `flow_id` (body field; see uncaught
exceptions above).

```python
await messenger.publish("alert.normalized", alert, flow_id=alert.alert_id)
# or omit flow_id → Kontiki generates a 12-hex id and propagates it
```

Logs then carry the default columns (`short_instance_id`, unpadded `levelname`,
padded `flow_id`). The filter sets the whole `flow_id` field, including brackets:

```text
… - a1b2c3d4e5f6 - INFO - [no flow]            - Service setup completed
… - a1b2c3d4e5f6 - INFO - [flow=a1b2c3d4e5f6]  - Message received on alert.normalized
… - a1b2c3d4e5f6 - INFO - [flow=a1b2c3d4e5f6]  - Call: get_recipients_for_alert(...)
```

**Day to day:** in [KontikiTUI](https://github.com/kontiki-org/kontiki-tui) →
**Logs** tab, filter on the id (e.g. `a1b2c3d4e5f6` or `[flow=a1b2c3d4e5f6]`).
lnav aggregates the files under `logging.directory`, so you see the whole path in
one place.

**Gotcha:** If you declare your own `formatters`, Kontiki does not rewrite them —
include `%(flow_id)s` (and `%(short_instance_id)s` / `%(service_name)s` if you
want them in the line). Filters are still attached, so those fields exist on
every record. When `formatters` is omitted, the default line already includes
`short_instance_id` and `flow_id` (not `service_name` — that stays in the
filename). `[no flow]` is only for lines **outside** a handler (setup, heartbeat,
AMQP connect).

---

### `@on_event` delivery modes

Three modes. Default first — the one you want most of the time — then the two
special cases.

**Same service vs different services:** delivery modes below talk about
**instances of one service** (replicas). Separately: if **two different
services** both `@on_event("same.event")`, each has its own queue
(`{service}.{event}.queue`), so **both services receive a copy** — then within
each service, default / broadcast / session applies to that service’s instances.

```mermaid
flowchart TB
  Pub[Publisher] --> E[same.event]
  E --> Q1[("email-notifier.same.event.queue")]
  E --> Q2[("telegram-notifier.same.event.queue")]
  Q1 --> EN[email-notifier<br/>instances compete or fan-out]
  Q2 --> TN[telegram-notifier<br/>instances compete or fan-out]
```

```mermaid
flowchart LR
  subgraph S["Service X — three instances"]
    A1[X #A]
    A2[X #B]
    A3[X #C]
  end
  P[Publisher]
  P -->|default| Q1[(X shared queue)]
  Q1 --> A1
  Q1 -.-> A2
  Q1 -.-> A3
  P -->|broadcast| QA[(queue · X #A)]
  P -->|broadcast| QB[(queue · X #B)]
  P -->|broadcast| QC[(queue · X #C)]
  QA --> A1
  QB --> A2
  QC --> A3
  P -->|in_session| QS[(queue · X #B)]
  QS --> A2
```

*(Dotted = competing consumers: one winner per message among instances of X.
Broadcast = every instance of X. Session = one pinned instance of X.)*

#### Default — one shared queue, competing consumers

**What it does:** All **instances of this service** share **one** queue bound to
the event type. Each message is delivered to **exactly one** instance
(load-balanced by the broker).

```python
@on_event("alert.normalized")
async def on_alert(self, payload):
    await self.delegate.handle(payload)
```

```mermaid
flowchart LR
  Pub[Publisher] --> E[alert.normalized]
  E --> Q[("alert-engine.alert.normalized.queue")]
  subgraph AE["alert-engine"]
    W{one winner}
    A["instance A"]
    B["instance B"]
    C["instance C"]
  end
  Q --> W
  W --> A
  W -.-> B
  W -.-> C
```

**When:** Do this job once — send a notification, write a row, run a workflow
step. Scale out by adding instances; throughput goes up, side effects stay
once-per-message.

**Gotcha:** Do not put per-instance local state updates here (cache drop,
reload). Only one replica would see the event — use `broadcast` for that.

#### `broadcast=True` — every instance must see the event

**What it does:** Each **instance of this service** binds its **own** queue to
the event. A single publish is delivered to **all** running instances of that
service (fan-out), not to just one worker.

**Use cases:**

1. **Local cache invalidation** — Config or catalog changed; every replica must
   drop its in-memory cache, not only one lucky instance.
2. **Warm / reload signal** — “Reload rules from disk”, “rotate credentials”:
   each process applies the change locally.
3. **Presence / liveness side effects** — e.g. each instance refreshes a local
   metric gauge or reconnects a sidecar when `platform.reconfigure` fires.

```python
@on_event("catalog.changed", broadcast=True)
async def on_catalog_changed(self, payload):
    await self.delegate.reload_local_cache()
```

```mermaid
flowchart TB
  Pub[Publisher] --> E[catalog.changed]
  subgraph Cat["catalog-service"]
    QA[("…queue · instance A")]
    QB[("…queue · instance B")]
    QC[("…queue · instance C")]
    A["instance A<br/>reload cache"]
    B["instance B<br/>reload cache"]
    C["instance C<br/>reload cache"]
  end
  E --> QA --> A
  E --> QB --> B
  E --> QC --> C
```

**Gotcha:** N instances ⇒ N deliveries ⇒ N side effects. Do not use broadcast
for “do this job once” (send email, write DB row). That belongs on the default
competing queue. The per-instance queue dies with the process (`exclusive` +
`auto_delete`); a replica that restarts gets a new `instance_id` and a new
queue.

#### `in_session=True` — talk to one specific instance

**What it does:** Each instance declares its **own** queue
(`{service}.{event}.{instance_id}.queue`, `exclusive` + `auto_delete`) bound to
`event_type.<instance_id>`.
Clients first `open_session(service_name)` or `open_session(peer="…")` (RPC),
then publish through the
returned `EventSession`, which routes to **that instance of that service** and
attaches a `session_id` header. Other replicas do not compete on the
target’s queue (same per-instance queue pattern as `broadcast`, different
binding).

**Use cases:**

1. **Sticky interactive client** — A TUI / admin UI opens a session to one
   backend instance and streams UI-specific events (progress, prompts) only
   there, so replies and state stay on the same process.
2. **Per-connection push** — WebSocket gateway or long-lived agent pinned to
   instance X; only X should receive `user.notify` for that connection.
3. **Debug / operator attach** — “Attach to instance `abc` and dump its local
   state” without waking every replica.

```python
# Service — only the targeted instance runs this handler
@on_event("ui.progress", in_session=True)
async def on_ui_progress(self, payload):
    await self.delegate.forward_to_local_client(payload)


# Client — pin to one instance, then publish into that session
session = await messenger.open_session(peer="ui_gateway")  # or open_session("ui-gateway-service")
await session.publish("ui.progress", {"pct": 40})
```

```mermaid
sequenceDiagram
  participant C as Client
  participant Bus as AMQP
  participant A as ui-gateway #A
  participant B as ui-gateway #B

  C->>Bus: open_session(ui-gateway-service)
  Bus->>B: handshake RPC
  B-->>C: instance_id=B, session_id
  Note over A: same service, other instance — ignores
  C->>Bus: publish ui.progress.B
  Bus->>B: only #B in_session queue
  B-->>B: forward to local client
```

**Reply on the same session.** In the `@on_event(..., in_session=True)` handler,
`messenger.get_session()` returns an `EventSession` toward the sender, with
the same `session_id`. The call reads the handler context and performs no RPC.
`publish` uses the key `event_type.{instance_id}`, so the other replicas of
the sender do not receive the reply.

The object from `open_session` carries the first publish and any later publish
the initiator starts on its own. A reply to the event being handled uses
`get_session()`. The context lasts until the handler returns. To publish after
the handler returns, keep that `EventSession`.

`get_session()` raises `RuntimeError` when the current handler is not a session event.

Several exchanges can share the pair. The payload carries the business id (`ref`) that distinguishes them.

```python
# Peer — answer the instance that published work.step
@on_event("work.step", in_session=True)
async def on_step(self, payload):
    await self.messenger.get_session().publish(
        "work.reply",
        {"ref": payload["ref"], "n": payload["n"]},
    )


# Caller — the next step, still on the same session
@on_event("work.reply", in_session=True)
async def on_reply(self, payload):
    await self.messenger.get_session().publish(
        "work.step",
        {"ref": payload["ref"], "n": payload["n"] + 1},
    )
```

**Gotcha:** `in_session` and `broadcast` cannot both be true. If the target
instance dies, session publishes will not be picked up by another replica —
the client must open a new session. A reply is addressed to the sender
instance of the event being handled; if that process is gone, the reply is
lost the same way. The per-instance queue dies with the process.

#### Targeted RPC — `instance_id=`

**When:** You already have an `instance_id` (from `list_instances`, a session,
or an event) and need **one request / one reply** on that process. Same idea
as `in_session`, for RPC. There is no RPC broadcast.

```python
await messenger.call("worker-service", "reload", instance_id=instance_id)

pinned = RpcProxy(messenger, peer="worker", instance_id=instance_id)
await pinned.reload()
```

`peer` / `service_name` stay XOR; `instance_id` is independent. Omit it for
competing consumers on `{service}.{method}.queue`. Every `@rpc` method binds
both that shared durable queue and `{service}.{method}.{instance_id}.queue`
(`exclusive` + `auto_delete`). Unknown or dead id → `RpcTimeoutError`.

Callers that want every live replica ask the registry for the id list, then
loop (see `list_instances` above). Runnable example: `examples/rpc/`
(`make run-registry`, two `make run-rpc-service`, then
`make run-rpc-instance-example`).

---

### Event delivery: `max_attempts`

**When:** A competing `@on_event` handler can fail transiently and the message
should be tried again, then kept.

```python
@on_event("jobs.run", max_attempts=3)
async def on_job(self, payload):
    await self.delegate.run_job(payload)  # may raise
```

A failed delivery is `basic.reject` with requeue. The broker counts those
failures against `x-delivery-limit` (`max_attempts - 1`, so the default 3 is
three deliveries) and waits before the next one: 1 s, then 2 s, capped at 30 s.
The next failure after the limit moves the message to `{service}.{event}.failed`
(10 000 messages, no TTL). Each failed attempt is recorded as an exception.

LavinMQ ≥ 2.11 is the reference broker. The work queue is a standard durable
queue. A `nack` during shutdown counts as a delivery and is delayed. RabbitMQ
≥ 4.3 hosts the same declaration as a quorum queue. On that broker a shutdown
`nack` does not burn an attempt, and the move to the failed queue is
at-least-once. On LavinMQ that move is at-most-once.

`broadcast` and `in_session` use an exclusive queue with a single consumer.
A handler failure drops the message. `max_attempts` does not apply.

```mermaid
sequenceDiagram
  participant B as Broker
  participant H as Handler
  B->>H: deliver #1
  H--xB: raise
  Note over B: requeue
  B->>H: deliver #N (limit)
  H--xB: raise
  Note over B: retain
```

Omit `max_attempts` to use `kontiki.amqp.max_attempts` (default 3). The minimum
is 1. A bad payload still burns the attempts: validate before publishing when
the sender can.

### Retained messages

**When:** A competing handler has exhausted `max_attempts`. The payload should
be inspected, tried again, or discarded.

The message stays in `{service}.{event}.failed`. Three registry RPCs act on
that queue, oldest first. They return `ENTRYPOINT_UNAVAILABLE` when no live
instance (`active` or `degraded`) still declares that event as `competing`.
`broadcast` and `in_session` are not retained.

`list_failed_messages(service_name, name, limit)` returns `count` (how many
are retained) and `messages` (the oldest bodies, up to `limit`). The call
leaves the messages in place.

`replay_failed_messages(service_name, name, count)` republishes the oldest
messages and removes each one after the publish is confirmed. It returns
`replayed`. The publish is a new event: delivery counters start at zero, and
any live instance of the service may take it. There is no choice of replica.
The handler must accept the same payload twice. Work already committed is not
undone.

`drop_failed_messages(service_name, name, count)` removes the oldest messages
without republishing them. It returns `dropped`. A count of 0 removes nothing.
When fewer messages are waiting, `replayed` or `dropped` is how many were
waiting.

---

## Running services

### `@task` — periodic work that stays in Kontiki

**When:** Polling, sweeps, or calendar work that belongs to a service.
The work keeps the same process, logs, registry health, messaging, and config as
the rest of the service.

```python
@task(interval="app.poll_interval_seconds", immediate=True)
async def poll(self):
    ...

@task(cron="* * * * *")
async def every_minute(self):
    ...
```

Runnable example: `examples/task/` (`make run-task-service`).

Interval config keys resolve as a string argument (see `@task` /
`resolve_task_interval`). Cron expressions use `use_config=True` when the
value comes from YAML (`@task(cron="app.backup.schedule", use_config=True)`).
`enabled_if_present="app.feature"` arms the task only when that key is in the
file. Once the key is present, a missing or invalid schedule fails startup.

**Gotcha:** Invalid or missing config should fail loudly at startup — prefer
that over silent fallbacks in production paths. Each replica runs the task:
two instances mean two ticks.

### Optional AMQP — the work does not need the bus

**When:** A `@task` (or local HTTP) does its job without the broker — a periodic
database dump, a filesystem sweep — and that job must still run when the broker
is down. When the broker is up, the same process should still get the Kontiki
stack: registry, heartbeats, exception reporting, TUI / Monitor.

```yaml
kontiki:
  amqp:
    required: false
```

The task is independent of AMQP. HTTP and `@task` start without waiting for the
broker. As soon as the broker is reachable, the service registers, heartbeats, and
reports uncaught exceptions like any other Kontiki process. `publish` / `call`
raise `AmqpDisconnectedError` while disconnected. There is no
local buffer of messages or exceptions. A later broker outage does not stop the
process.

**Gotcha:** `registration.disable: true` hides the service forever. Optional AMQP
still registers when the broker is up. If both are set, disable wins. `@rpc` /
`@on_event` with `required: false` is valid: consumers start at the first
successful connect. Orchestrator liveness is the PID, not registry
`GET /live/{service}` (503 until the registry sees a heartbeat).

### Disabled AMQP — no broker in this deployment

**When:** The same service class runs with the bus in one environment and
without a broker in another — for example a notifier that is also an external
sentinel. That deployment must not connect, register, or declare queues.

```yaml
kontiki:
  amqp:
    disable: true
```

`disable: true` alone is enough. `amqp.url` may be omitted. `@http` and `@task`
start. Declared `@rpc` / `@on_event` are not consumed; their `use_config` keys
are not resolved. Registration and heartbeats stay off without
`registration.disable: true`. `publish` / `call` raise `AmqpDisconnectedError`.

**Gotcha:** Writing `required: true` or `registration.disable: false` beside
`disable: true` fails startup. This is not `required: false`: there is no
background reconnect and no registry when the broker comes back. Orchestrator
liveness is the PID; `/live/{service}` stays **503**.

---

### `logging.directory` — one log file per instance

**When:** You run services (often replicas) on a shared volume and browse logs
with [KontikiTUI](https://github.com/kontiki-org/kontiki-tui) / lnav.

**Recommended:** set `logging.directory` and omit `handlers.*.filename`.

**Why this mode:**

- **Replicas** — one YAML for every instance; Kontiki derives a unique path from
  `service_name` + a 12-hex prefix of `instance_id`, so two processes never
  overwrite the same file by accident.
- **TUI / lnav** — predictable names
  (`OrderService-a1b2c3d4e5f6.log`) so tooling can resolve service + instance and
  join the registry (e.g. group filter) without per-service path conventions.
- **Aggregated streams** — the default line format includes a fixed-width
  `short_instance_id` (process instance) and padded `flow_id`. `levelname` is
  unpadded (`INFO` vs `ERROR` / `DEBUG` shifts the rest of the line). The
  **service** name stays in the log
  **filename** (and registry / TUI).
- **Less YAML** — share handlers in a common config; service files keep real
  knobs (`http.port`, `registration.group`, `heartbeat.interval`), not
  copy-pasted filenames.

Path Kontiki writes:

```text
{logging.directory}/{service_name}-{short_instance_id}.log
```

```yaml
# common.services.yaml
kontiki:
  amqp:
    url: amqp://guest:guest@lavinmq/

logging:
  directory: logs
  handlers:
    file:
      class: logging.handlers.RotatingFileHandler
      level: INFO
      maxBytes: 10485760
      backupCount: 5
  root:
    handlers: [file]
    level: INFO
```

```yaml
# alert_engine.yaml — no filename
kontiki:
  http:
    port: 8005
  registration:
    group: business
```

Default line shape when you omit `formatters`:

```text
%(asctime)s - %(short_instance_id)s - %(levelname)s - %(flow_id)-19s - %(message)s
```

**Gotcha:** `directory` alone does not create a file handler — declare a
`FileHandler` / `RotatingFileHandler` / … yourself. If a file handler already
has `filename` and `directory` is set, that filename is **ignored** (warning)
and replaced by the Kontiki path. Without `directory`, an explicit `filename`
still works (legacy). Unsafe characters in `service_name` become `_` in the
path. If `loggers.kontiki` is omitted, it is injected so framework logs stay
visible under `disable_existing_loggers: true`.

---

### Config file merge — one logging style, many services

**When:** You run several services and want identical log handlers / levels,
without copy-pasting a `logging:` block into every YAML.

Pass multiple `--config` files; Kontiki deep-merges them (nested dicts overlay;
conflicting leaf values fail at startup).

Put the shared logging shape (including `logging.directory`) in a common file.
In each service file, set only true per-service knobs.

```yaml
# common.services.yaml — used by every service
kontiki:
  amqp:
    url: amqp://guest:guest@lavinmq/

logging:
  directory: logs
  handlers:
    file:
      class: logging.handlers.RotatingFileHandler
      level: INFO
      maxBytes: 10485760
      backupCount: 5
  root:
    handlers: [file]
    level: INFO
```

```yaml
# alert_engine.yaml — service-specific
kontiki:
  http:
    port: 8005
  heartbeat:
    interval: 5
```

```bash
kontiki-runner myapp.AlertEngineService \
  --config common.services.yaml \
  --config alert_engine.yaml
```

Same pattern for AMQP URL, registration defaults, etc.: declare once in common,
override leaves only where a service truly differs.

**Gotcha:** Redefining the same leaf with a *different* value in two files raises
`ConfigMergeError`. Prefer “common owns logging shape + `directory`; service owns
ports / intervals / group”. Do not duplicate the full formatter block in every
service file “just in case”.

---

### `cli.run` — one way to start every service

**When:** You want all services launched the same way (local, Docker, Compose,
Poetry scripts) instead of each reinventing argparse.

```python
# myapp/alert_engine/main.py
from kontiki.runner import cli
from myapp.alert_engine.service import AlertEngineService

def run():
    cli.run(
        AlertEngineService,
        "Alert Engine service.",
        version="0.1.0",
    )

if __name__ == "__main__":
    run()
```

```toml
# pyproject.toml
[tool.poetry.scripts]
myapp-alert-engine = "myapp.alert_engine.main:run"
```

```bash
myapp-alert-engine \
  --config common.services.yaml \
  --config alert_engine.yaml
```

Every service gets the same CLI: repeatable `--config` flags, merge order =
argument order, same runner lifecycle (logging, messaging, registry, HTTP, tasks).

**Gotcha:** `--config` is required at least once. Put shared defaults in the first
file, service overrides in the next — same merge rules as above.

---

## Beyond a service

### Standalone `Messenger` — gateway into Kontiki from anywhere

**When:** You already have an API in FastAPI, Django, Flask, a worker, a notebook…
and you do **not** want to rewrite it as a Kontiki service — but you want that
code to talk to Kontiki backends (RPC + events) on the same bus.

Standalone `Messenger` is the bridge: same `publish` / `RpcProxy` API as inside a
service, without `@http` / registry / the full container.

```python
from kontiki.messaging import Messenger, RpcProxy

async with Messenger(
    amqp_url="amqp://guest:guest@localhost/",
    standalone=True,
    client_name="edge-api",
) as messenger:
    await messenger.publish("alert.normalized", alert)
    subscription = RpcProxy(messenger, service_name="subscription-service")
    recipients = await subscription.get_recipients_for_alert(alert=alert)
```

Wire `start` / `stop` (or `async with`) into your host framework’s lifecycle
(FastAPI lifespan, Django startup, etc.).

Other fits:

- **CLI / batch / external schedulers** — kick a Kontiki pipeline without embedding the service
- **Migration path** — grow Kontiki backends gradually; edge stays on your current stack
- **Tests / scripts** — one-shot publish/call against a live broker

**Gotcha:** Standalone is a **client**, not a service: no `@on_event` consumer, no
heartbeat registration unless you build that yourself. The broker must be up.
Prefer one long-lived messenger per process, not a new connection per request.

---

### Integration testing helpers

**When:** Behave / integration tests need fake peers on the bus.

```python
from kontiki.testing import MockService, MockServiceManager, MockServiceRunner
from kontiki.messaging import on_event, rpc

class SubscriptionServiceMock(MockService):
    name = "subscription-service"

    @rpc
    async def get_recipients_for_alert(self, alert):
        self.remote_call_manager.store_call_args(alert)
        return self.remote_call_manager.get_return_value()
```

Queue return values with `manager.add_remote_return_value(...)`, assert with
`get_remote_calls` / `get_events` / `get_http_requests`.

**Gotcha:** Return values are a FIFO. Exhausting the queue raises
`No more values to return` — leftover bus traffic can consume presets if the
broker is shared with other publishers.

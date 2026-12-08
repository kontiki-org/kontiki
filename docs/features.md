# Kontiki – Features

Kontiki is a Python runtime for distributed services, built on AMQP (aio-pika)
and asyncio. Together with the registry, [KontikiTUI](https://github.com/kontiki-org/kontiki-tui),
and [kontiki-monitor](https://github.com/kontiki-org/kontiki-monitor), it is
**one stack** for business services, ops jobs, and monitoring. Everyday
distributed-system needs stay in that model; extra tooling is for specialized
problems, not the common path.

- **Write only your business logic**: Kontiki manages the AMQP connection (LavinMQ, or RabbitMQ 4.3), message routing (RPC, events, sessions, broadcast), service lifecycle and configuration merge for you.
- **Run several instances of the same service to scale out**: Kontiki uses asyncio to handle many concurrent requests per process, and you can add more service instances to scale horizontally without dealing with threads yourself.
- **Design service interactions as messages**: combine RPC, events, broadcast and per‑instance sessions to describe how services collaborate, while Kontiki takes care of the AMQP wiring for you.
- **Keep environments aligned**: drive differences between development, staging and production through configuration and a unified way to start services, not ad‑hoc scripts.
- **Same model for ops**: a backup dump, a notifier, and a domain service are the same kind of process — registry, exceptions, TUI — even when the work itself does not need the bus (`amqp.required: false`).

This document summarizes the main features Kontiki offers out of the box.

---

## Service structure (recommended)

Keep the **service class** as a thin layer that only exposes entrypoints: methods decorated with `@rpc`, `@on_event`, `@http`, or `@task`. Attach **delegates** as class attributes (objects inheriting from `ServiceDelegate`). The container discovers them, injects itself so they can access config and the service instance, and runs their `setup` / `start` / `stop`. Put your business logic inside delegates; the service methods then only forward calls (e.g. `return await self.delegate.do_something(...)`). The **Messenger** is a delegate too: add it as a class attribute if the service must publish events or call other services via RPC. That way the service class stays focused on wiring entrypoints to delegates, and all domain logic lives in the delegates.

The **service name** used in the registry and for RPC/event routing is the class name by default. To use a user-defined name (e.g. for deployment or to decouple from the class name), set the `name` class attribute.

Delegates read the merged file on `self.container.config`. A class attribute `config_model` (a Pydantic model) validates the service's own top-level keys at setup; the instance is `self.container.settings`. See [configuration.md](configuration.md).

```python
from kontiki.delegate import ServiceDelegate
from kontiki.messaging import Messenger, on_event, rpc


class MyDelegate(ServiceDelegate):
    async def setup(self):
        # init from self.container.config
        pass

    async def start(self):
        # optional: start background tasks / open connections
        pass

    async def stop(self):
        # optional: stop background tasks / close connections
        pass

    def do_something(self, x):
        # business logic
        return x * 2

    async def handle_thing(self, payload):
        # business logic
        return {"processed": payload}


class MyService:
    name = "compute-api"  # optional; overridden by kontiki.service_name when set
    delegate = MyDelegate()
    messenger = Messenger()  # delegate: publish events, RPC to other services

    @rpc
    async def compute(self, x):
        return self.delegate.do_something(x)

    @on_event("thing_happened")
    async def on_thing(self, payload):
        result = await self.delegate.handle_thing(payload)
        await self.messenger.publish("thing_processed", result)
```

---

## RPC

RPC in Kontiki is a **synchronous request/reply call over AMQP**: the caller waits for a response, while Kontiki handles routing, correlation, timeouts, and error mapping.

- **Logical service name** : RPC queues and registry identity use, in order,
  `kontiki.service_name` (config), the class `name` attribute, then the Python
  class name. Use config when the same binary must expose distinct deployment
  identities on one mesh.
- **Server** : Decorate methods with `@rpc` or `@rpc(include_headers=True)` to
  expose them. Declare expected client failures with
  `@rpc(errors=[SomeError, …])` : each listed class must expose a non-empty
  string class attribute `code` (inheritance OK). `raise SomeError("…")` becomes
  `RpcClientError` with that code and `str(exception)` — not reported as
  uncaught. `return` / `yield rpc_error(code, message)` remains valid; when
  `errors=` is a list (including `[]`), the code must be in the list or be
  `INVALID_ARGUMENT`, otherwise the caller gets `INTERNAL_ERROR` and the
  mismatch is reported. Omit `errors=` for today’s behaviour: every `raise` is
  a server error. Reserved codes that must not be declared as business codes:
  `INVALID_ARGUMENT`, `INTERNAL_ERROR`, `RPC_TIMEOUT`. Unlike `@http(errors=)`
  (OpenAPI documentation beside `http_error_handlers`), `@rpc(errors=)` is the
  contract and the mapping.
- **Typed arguments** : Annotate parameters (and optionally the return type) with
  types Pydantic can validate (`str`, `int`, `list[…]`, `BaseModel`,
  `Model | None`, …). Kontiki runs `TypeAdapter` on each annotated argument
  before the handler. A validation failure is a **client** error
  `INVALID_ARGUMENT` / `"Invalid argument"` (not `INTERNAL_ERROR`), including
  when `errors=` is declared. Parameters without a hint are unchanged. `self`,
  `container`, and `_headers` are never validated as contracts.
- **Client** : Create a `Messenger` (standalone or from a container), then use
  `RpcProxy`. Prefer `RpcProxy(messenger, peer="alert_engine")`, which resolves
  `kontiki.peers.alert_engine`. Use `service_name="…"` for fixed platform
  targets (e.g. the registry). Or call
  `messenger.call(service_name, method_name, *args, **kwargs)` — target and
  method are positional-only; remaining keywords are handler arguments plus
  `extra_headers`, `flow_id`, and `instance_id`. Exceptions:
  `RpcClientError`, `RpcServerError`, `RpcTimeoutError`.
- **Instance** : `call(..., instance_id=)` and `RpcProxy(..., instance_id=)`
  (with `service_name` or `peer`) route to `{service}.{method}.{instance_id}`.
  Omit `instance_id` for competing consumers on the shared queue. Empty or
  whitespace id fails fast. Unknown or dead id → `RpcTimeoutError`.
- **Headers** : With `include_headers=True`, the handler receives a `_headers` argument containing AMQP headers.
- **Respond then continue** : An `@rpc` handler may **`yield`** once to send the
  RPC reply immediately, then keep running in the **same** handler on that
  instance (`flow_id`, work-in-flight, shutdown drain). Use this when the
  caller needs a quick ack and the rest of the work must stay on the accepting
  process. A plain `return` is unchanged. Yield `rpc_error(...)` to fail
  admission without running the continuation. Exceptions before the yield follow
  the usual client / server rules (`errors=` mapping included); after the yield
  they do not change the reply already sent (reported if uncaught reporting is
  on), even when the type is listed in `errors=`. Blocking work after the yield
  should use `asyncio.to_thread` (or async APIs) so the event loop is not
  stalled.

```python
@rpc
async def push(self, source_uri, dest_url):
    job_id = new_id()
    yield {"ok": True, "job_id": job_id}  # caller unblocked
    await self.delegate.transfer(job_id, source_uri, dest_url)
```

---

## Events

Events in Kontiki are **asynchronous messages over AMQP**: publishers fire-and-forget, and one or more consumers handle the event depending on the delivery mode (per-service, broadcast, or session-targeted).

- **Handler** : `@on_event("event_type")`, `@on_event(["type_a", "type_b"])`, or
  `@on_event("config.key", use_config=True)`. With `use_config=True`, the resolved
  value is a string or a list of strings. An empty list fails fast at startup.
  A list declares **one queue and one bind per type**; the same handler and
  options apply to every type. Options:
  - `include_headers=True` : pass message headers to the handler.
  - `max_attempts=N` : competing queues only. Overrides `kontiki.amqp.max_attempts`
    (default 3). Failed deliveries are retried with a delay. After N attempts
    the message stays in `{service}.{event}.failed`. The registry can list those
    messages, replay the oldest ones, or drop them. A replay is a new event;
    the handler must tolerate the same payload twice.
  - `broadcast=True` : every instance of the service receives the event (per-instance
    exclusive queue). The first handler failure drops the message.
  - `in_session=True` : event is targeted at a specific instance within a session
    (mutually exclusive with `broadcast`). Same drop-on-failure rule as `broadcast`.
- **Typed payload** : Annotate the handler payload parameter. Kontiki validates
  it with `TypeAdapter` before the handler runs (same family of types as RPC).
  A validation failure **acks and drops** the message: no handler call, no
  retry, no failed-queue retention (the payload is not replayable as-is).
  Handler failures after a valid payload still follow the retry / failed-queue
  rules above. Untyped handlers are unchanged.
- **Publisher** : `messenger.publish(event_type, payload, extra_headers=...)`.
  AMQP payloads use **JSON** as the only format (V2.0+). HTTP request/response
  bodies use JSON independently.

---

## HTTP

HTTP entrypoints are a **built-in façade**: they let you expose and document a small HTTP surface *in the same service and with the same configuration model* as your AMQP entrypoints (validation, error mapping, OpenAPI/Swagger), so you can ship service APIs and operational endpoints without having to add and maintain a separate Flask/FastAPI layer.

- **Routes** : Decorate methods with `@http(path_or_config_key, method, use_config=False, ...)`. Methods receive the aiohttp `request`; for POST/PUT/PATCH with `validate_request=True`, a validated `body` (from `request_model`) is passed as well.
- **Disabled** : `kontiki.http.disable: true` (default `false`). The process does not bind an HTTP port. `use_config` route paths are not resolved, so this deployment does not need those keys. RPC, events, and tasks still run.
- **Options** : `version`, `summary`, `description`, `tags`, `request_model`, `response_model`, `status_code`, `responses`, `errors`, `skip_documentation`, `validate_request`. Use your own config namespace for paths when `use_config=True`.
- **Error mapping** : On the service class, set `http_error_handlers = {SomeError: (status_code, "message")}`. List exception types in `errors=[...]` on the decorator for documentation. When a handler raises a mapped exception, the response is the configured status and body. aiohttp `HTTPException` is a controlled HTTP response.
- **Flow correlation** : Each `@http` handler gets a `flow_id` (12 hex) at entry. Normalized responses include the header `flow_id` (same value as in service logs). Inbound `flow_id` on the request is ignored. `publish` / `call` during the handler propagate the id on AMQP headers.
- **Documentation** : OpenAPI and Swagger UI are registered automatically when `http.documentation.enabled` is true (path template and title/description are configurable under `kontiki.http.documentation`).

---

## Sessions (targeted events)

A session pairs two instances. Events on that session reach the peer instance chosen by the handshake, and a reply reaches the instance that sent the event.

1. **Open a session** : `session = await messenger.open_session("ServiceName")` or
   `await messenger.open_session(peer="ui_gateway")` (resolves `kontiki.peers.…`).
   This performs an internal RPC handshake and returns an `EventSession`. The caller keeps this object for the first publish, and for a later publish it starts on its own.
2. **Publish in session** : `await session.publish("event_type", payload)`. The event is routed to that instance and carries a `session_id` header.
3. **Reply** : inside `@on_event(..., in_session=True)`, `messenger.get_session()` returns an `EventSession` toward the sender, with the same `session_id`. The call is synchronous and performs no RPC. `publish` routes to that sender instance.

`get_session()` raises `RuntimeError` when the current handler is not a session event. The handler context lasts until the handler returns, including a long await. To publish after the handler returns, keep the `EventSession` returned by `get_session()`.

Several exchanges can share the same pair of instances. The payload carries the business id that distinguishes them. The session identifies the two processes.

If a process exits, its `in_session` queue exits with it. Later events on that session are lost. Open a new session.

Handlers that receive session events use `@on_event("event_type", in_session=True)`.

---

## Tasks (periodic)

Tasks in Kontiki are **scheduled coroutines** in the service event loop: a fixed interval, or a local crontab expression.

- **`@task(interval=…, immediate=True|False)`** : Run periodically. `immediate=True` (the default for intervals) runs once at startup, then on the interval. The method can be async.
- **Interval** : a number of seconds (literal), or a **config key string** resolved at service start (e.g. `@task("app.cleanup.interval")` or `@task(interval=10)`). Use your own config namespace, not `kontiki.*`.
- **`@task(cron="0 2 * * *")`** : Unix crontab, 5 fields (`minute hour day month weekday`), process local timezone. `interval` and `cron` are mutually exclusive. Default `immediate=False` (wait until the next occurrence). `immediate=True` runs once at startup, then on the calendar. A tick that wakes late still runs; the next occurrence is computed from now (no catch-up of missed ticks while the process was down). Each replica runs the task.
- **Cron from config** : `@task(cron="app.backup.schedule", use_config=True)`. Missing or invalid expressions fail at startup.
- **`enabled_if_present="app.feature"`** : the task is armed only when that config key is in the file. The process starts, and the registry catalog does not list a task left out. Once the key is present, a missing or invalid interval or cron fails startup. The key is the feature switch; it is separate from the schedule.

Runnable example: `examples/task/` (`make run-task-service`) — an interval task every 10 seconds, and `@task(cron="* * * * *")` which logs once a minute.

---

## Running a service

**Recommended: executable via `cli.run`**

Expose your service as a CLI command (like the Kontiki registry) so users run a single executable with `--config`:

1. In your package, call `cli.run` from an entry function:

```python
# e.g. myapp.main
from kontiki.runner import cli
from myapp.service import MyService

def run():
    cli.run(
        MyService,
        "Description of my service.",
        version="1.0.0",
        disable_service_registration=False,  # optional
    )
```

2. Declare the script in `pyproject.toml`:

```toml
[tool.poetry.scripts]
my_service = "myapp.main:run"
```

After `poetry install` (or `pip install`), the command `my_service --config config.yaml [--config other.yaml]` is available. The runner parses `--config` (required, repeatable), then starts the service class; methods decorated with `@rpc`, `@on_event`, `@http`, `@task` are discovered and registered automatically.

**Alternative: direct runner**

Without defining a script, you can start any service class with:

```bash
python -m kontiki.runner.__main__ <module.path.ServiceClass> --config config.yaml [--config other.yaml] [--version 1.0.0] [--disable-service-registration]
```

---

## Configuration

- **Merge** : Multiple YAML config files can be merged with `--config file1.yaml --config file2.yaml`. Nested dicts are combined; new keys from later files are added. The same leaf key with the same value logs a warning; conflicting leaf values raise an error (later files do **not** override earlier ones).
- **Validation** : At setup, the `kontiki` mapping is checked. An unknown key, a wrong type, or a forbidden combination (for example `amqp.disable: true` with `amqp.required: true`) stops the process before delegates. The validated object is `container.kontiki`. `logging` is not part of that check.
- **Service model** : Optional class attribute `config_model`. Its fields are top-level keys the service owns (`app`, `public`, …). The validated instance is `container.settings`. Absent attribute: no check of those keys, `settings` is `None`.
- **Parameters** : `get_parameter(config, "path.to.key", default)` and `get_kontiki_parameter(config, "amqp.url", default)` read from the merged config using **dot-separated paths** (e.g. `app.http.port`). Use your own namespace (e.g. `app.*`) for private application settings; **do not use the `kontiki.*` namespace** for your own keys. Registry-visible facts go under top-level `public` (see Service registry).
- **Paths from config** : For HTTP routes and event types, you can pass a config key and set `use_config=True` so the value is read from config at startup (e.g. different paths per environment). For task intervals, pass a config key string instead of a number (no `use_config` flag). For crontab expressions, use `@task(cron="app.backup.schedule", use_config=True)`.

---

## Logging

Top-level `logging` block (Python dictConfig). Kontiki injects identity and
`flow_id` filters on every handler.

- **Files** : Set `logging.directory` (recommended) and declare a `FileHandler` / `RotatingFileHandler` without `filename`. Kontiki writes `{directory}/{service_name}-{short_instance_id}.log` so replicas do not overwrite each other and KontikiTUI / lnav can join files to the registry. Without `directory`, an explicit `filename` is kept.
- **Line format** : If you omit `formatters`, the default is `short_instance_id`, `levelname` (unpadded), padded `flow_id`, then the message. The **service name is not in the line** — it is in the filename. `%(service_name)s` and `%(short_instance_id)s` remain on the record for custom formatters. If you declare your own formatters, include `%(flow_id)s` yourself; Kontiki does not rewrite them.
- **`flow_id`** : `[flow=…]` inside `@http` / `@rpc` / `@on_event` / `@task` (generated at entry, or reused from inbound AMQP `flow_id` for rpc/event). `[no flow]` outside a handler. Same value as the AMQP header and the HTTP response header `flow_id`.
- **Framework logs** : If `loggers.kontiki` is omitted, Kontiki injects it (`INFO`, propagate) so `disable_existing_loggers: true` does not hide framework lines.

See [configuration.md](configuration.md) and [advanced-features.md](advanced-features.md).

---

## AMQP broker

The reference broker is LavinMQ ≥ 2.11. RabbitMQ ≥ 4.3 runs the same declarations. `make run-amqp` starts LavinMQ; `BROKER=rabbitmq` starts RabbitMQ.

Two contracts when the work does not need the broker for every deployment.

- **Required (default)** : `kontiki.amqp.required: true`. If the broker is unreachable at start, setup fails and the process does not stay up. After start, a broker outage fails the `publish` / `call` in progress. The next call connects again when the broker is back. Shutdown does not reconnect.
- **Optional** : `kontiki.amqp.required: false`. Use when the work itself does not need the bus and must still run if the broker is down — for example a periodic database dump. `@http` and `@task` start even when the broker is down. As soon as it is reachable, the service uses it normally (registry, heartbeats, exception reporting, TUI / Monitor). A later broker outage does not stop the process. `publish` / `call` raise `AmqpDisconnectedError` while disconnected; there is no local buffer of messages or exceptions.
- **Disabled** : `kontiki.amqp.disable: true` (default `false`). The process does not connect: no queues, no registry, no heartbeat. `amqp.url` may be omitted. `@http` and `@task` start. Declared `@rpc` / `@on_event` are not consumed; their `use_config` keys are not resolved. `publish` / `call` raise `AmqpDisconnectedError`. The same class can run with the bus in another deployment that omits this flag. Writing `required: true` or `registration.disable: false` beside it fails startup.
- **vs `registration.disable`** : `kontiki.registration.disable: true` never registers. Optional AMQP registers when the broker is up. If both are set, disable wins (no registry client). `amqp.disable: true` turns registration off without that key.

Orchestrator liveness for `required: false` and `disable: true` services is the **process** (systemd / PID / container). Registry `GET /live/{service}` stays **503** until the registry sees the instance — forever under `disable: true`, and until the first heartbeat under `required: false`.

---

## Service registry (optional)

If the Kontiki registry service is running and registration is not disabled, the service registers itself and can:

- **Registration group** : Each registration includes a first-class `group` field (`kontiki.registration.group`, default `business`). It is a **free-form label** — as many groups as you need (`business`, `platform`, `batch`, a team name, …). Blank or whitespace is normalized to `business`. UIs (KontikiTUI) filter on this field to show one kind of service at a time; registry RPC and live probes still see the full fleet. Group is a view, not a visibility wall.
- **Configuration** : A top-level `public` mapping is sent as `config` on registration (`get_services` metadata and `registry.instance.registered`) when it is a non-empty dict. `kontiki`, `logging`, and other roots (e.g. `app`) stay in the process. Absent or empty `public`: no `config` field. UIs (KontikiTUI) show that mapping for the selected instance.
- **Entrypoint contracts** : Registration `entrypoints` list the armed RPC,
  events, HTTP routes, and tasks. For typed RPC / event handlers, Kontiki
  exports JSON Schema from the hints (`TypeAdapter` / Pydantic): RPC
  `parameters` (name, required, optional default, schema), optional `return`,
  event `payload_schema`. When `@rpc(errors=…)` is a list, the entrypoint also
  exports `errors` as the declared business codes in declaration order
  (`[]` when the list is empty); the key is absent when `errors=` is omitted.
  Framework codes such as `INVALID_ARGUMENT` are not injected. A handler
  docstring becomes `description` when present. Untyped entrypoints stay
  name-only (`type`, `name`, `handler`, plus event `mode` / `max_attempts`).
  No export flag — annotate to publish a schema. The same list appears on
  `get_services` metadata and on `registry.instance.registered`.
- **Heartbeats** : Sent automatically at a configurable interval.
- **Degraded state** : Decorate a method with `@degraded_on`; it is called at each heartbeat. Return `True` or `(True, reason)` to report the service as degraded. On transition to `degraded`, `registry.instance.status_changed` includes an optional `reason` for alerting. Use your own logic (e.g. error count, dependency health).
- **Live probe** : The registry HTTP API exposes `GET /live/{service_name}` for orchestrators (Docker Compose / Kubernetes). Returns **200** if at least one instance is `active` or `degraded` (recent heartbeat), **503** otherwise. When `{service_name}` is the registry's own name (e.g. `ServiceRegistry`), returns **200** as soon as the registry HTTP server is up (no self-registration required). Prefer this over in-service HTTP probes on bus-only workers. With `amqp.required: false`, `/live/{service}` is **503** until the broker and registry see the instance, even if local HTTP or `@task` already run — use the process as the orchestrator probe in that case.
- **Instance census** : `list_instances(service_name)` (RPC) and `GET /instances/{service_name}` return the sorted list of live `instance_id` values (`active` or `degraded`). Unknown name, blank name, or no live instance → `[]` with HTTP **200** (not 503). The registry's own name is not special-cased: if `ServiceRegistry` is not registered, the list is `[]` even though `GET /live/ServiceRegistry` is 200. Callers that need every replica compose `list_instances` then `call(..., instance_id=)` with per-call error handling. Rich fleet view remains `get_services`.
- **Failed messages** : For a competing event still declared by a live instance (`active` or `degraded`), three RPCs act on `{service}.{event}.failed`, oldest first. `list_failed_messages(service_name, name, limit)` returns `count` and the oldest bodies, and leaves the messages in place. `replay_failed_messages(service_name, name, count)` republishes that many and removes each one after the publish is confirmed; it returns `replayed`. `drop_failed_messages(service_name, name, count)` removes that many without republishing; it returns `dropped`. A count of 0 removes nothing. When fewer messages are waiting, the returned number is how many were waiting. If no live instance declares that event as competing, all three return `ENTRYPOINT_UNAVAILABLE`. `broadcast` and `in_session` are not retained.
- **Event / exception tracking** : The registry records bus hops (`get_events`) and exception records (`get_exceptions`) separately. An exception is not a hop. Both share one retention policy (`activity_tracker.*`). `get_filtered_exceptions(filter_field, value)` compares a top-level field by exact equality. Clients can also call `ServiceRegistryProxy(messenger).get_services()`, `list_instances()`, and filter by status (e.g. degraded).
- **Context annotations** : `await self.delegate.add_context({...})` records business context (e.g. a decision) in the registry event timeline. The entry carries `event_type` `registry.context.recorded`, the context payload, a unique `context_id`, and is stamped `flow_id`, `hop_id`, `entrypoint`, `operation` from the handler scope. It shares the activity retention (`activity_tracker.*`) and is not published on the bus for subscribers.
- **Uncaught exceptions** : By default (`kontiki.registration.report_uncaught_exceptions: true`), uncaught exceptions in RPC, unmapped HTTP, `@on_event`, and `@task` are reported via the same path as `ServiceDelegate.publish_exception(exception)`. The record carries `entrypoint`, `operation`, and `flow_id` from the handler scope. That path does not depend on `registration.group`: an ops dump and a domain service have the same reporting bar. Mapped HTTP errors (`errors=` / `http_error_handlers`), aiohttp `HTTPException`, returned or yielded `rpc_error` under a valid contract, and RPC raises mapped by `@rpc(errors=)` are not reported. An undeclared `rpc_error` code when `errors=` is a list is reported as a contract violation. An unlisted `raise` in an RPC handler remains uncaught. Set the option to `false` to opt out.
- **Lifecycle events** : The registry publishes AMQP events on the standard event exchange when instances register or deregister, when computed status changes, or when a client reports an exception. Event types: `registry.instance.registered`, `registry.instance.deregistered`, `registry.instance.status_changed`, `registry.exception.recorded`. Subscribe with `@on_event(...)` like any other event. `registry.exception.recorded` is bookkeeping for Monitor; it is not stored in `get_events`.
- **Status changes** : Instance status is `active`, `degraded`, or `down`. `registry.instance.status_changed` is published on transitions (not on register/unregister). A newly registered instance is `down` until its first heartbeat; missed heartbeats mark it `down` after `heartbeat_interval × 3`.

If the registry **service** is down but the broker is up, the process still starts: registration has no consumer until the registry is back. If the **broker** is unreachable, default `amqp.required: true` fails startup.

---

## Serialization

- **V2.0+** : JSON is the only supported AMQP format. Annotated RPC / event
  parameters are validated with Pydantic `TypeAdapter` (models, scalars,
  generics, `T | None`, …). RPC mismatches are client errors
  (`INVALID_ARGUMENT`); event mismatches are dropped. Coercion follows
  Pydantic v2 defaults (lax). `response_model=` on `messenger.call()` still
  rebuilds a successful RPC result on the caller. HTTP request/response bodies
  use JSON independently.

---

## Delegates

Services should attach **delegates** (objects inheriting from `ServiceDelegate`) and implement `setup`, `start`, `stop`. The container injects itself and calls these lifecycle methods. Use delegates to keep the service class thin and factor out dependencies (e.g. DB, external APIs) or shared logic.

---

## Testing (helpers)

Kontiki ships with lightweight testing utilities under `kontiki.testing` to help you run **mock services** alongside your system under test (including in synchronous environments like Behave):

- Define a mock service by subclassing `MockService` and using the usual entrypoint decorators (e.g. `@on_event`) to capture calls/events.
- Register mocks in a `MockServiceManager`, then run them in a background thread with `MockServiceRunner`.
- Drive your system and assert on captured inputs:
  - **Events**: store and query emitted events (`event_manager.store_event(...)`, then `manager.get_events("my-mock", wait_for_events=N, timeout=...)`).
  - **HTTP**: record received requests and optionally pre-program responses (`manager.get_http_requests("my-mock")`, `manager.add_http_response("my-mock", response)`).
  - **RPC**: record incoming call arguments and optionally pre-program return values (`manager.get_remote_calls("my-mock")`, `manager.add_remote_return_value("my-mock", value)`), and call your system via `runner.call("service-name", "method_name", ...)`.

For Behave integration tests using these helpers, see this repository's suite in `tests/integration/` and run:

- `make integration-test` (runs `@single_instance`, `@multi_instance`, `@task_service`, `@task_config_service`, `@registry`, `@service_name`, `@logging`, `@amqp_required`, `@http_disable`, and `@session`)

The suite covers RPC, events, tasks, registry, and multi-instance config merge (e.g. separate HTTP ports in complementary config files, without conflicting leaf keys).

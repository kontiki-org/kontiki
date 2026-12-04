.PHONY: \
	install test cov fmt lint check clean \
	integration-test integration-test-single integration-test-multi \
	integration-test-task integration-test-registry \
	integration-test-service-name integration-test-amqp-required \
	integration-test-http-disable integration-test-session \
	run-amqp down-amqp \
	run-rpc-service run-rpc-example run-rpc-instance-example \
	run-rpc-contracts-service run-rpc-contracts-inspect \
	run-rpc-client-errors-service run-rpc-client-errors-example \
	run-session-service run-session-example \
	run-simple-events-service run-simple-events-example \
	run-serialization-service run-serialization-example \
	run-registry run-registry-service run-registry-client \
	run-task-service \
	publish-kontiki-registry

PY ?= poetry run python
BROKER ?= lavinmq

install:
	$(PY) -m pip install -U pip setuptools wheel
	poetry install || true

poetry-update:
	poetry update

test:
	$(PY) -m pytest -q

fmt:
	$(PY) -m isort .
	$(PY) -m black .

lint:
	$(PY) -m flake8 kontiki tests

check: fmt lint

clean:
	rm -rf .venv .mypy_cache .pytest_cache .ruff_cache .coverage dist build

commit: test fmt lint
	@git status
	@echo "Committing with message: $(MSG)"
	git commit -am "$(MSG)"


# INTEGRATION TESTS
# -----------------------------------------------------------------------------

integration-test: run-amqp
	@$(MAKE) integration-test-single
	@$(MAKE) integration-test-multi
	@$(MAKE) integration-test-task
	@$(MAKE) integration-test-registry
	@$(MAKE) integration-test-service-name
	@$(MAKE) integration-test-logging
	@$(MAKE) integration-test-amqp-required
	@$(MAKE) integration-test-amqp-disable
	@$(MAKE) integration-test-http-disable
	@$(MAKE) integration-test-session

integration-test-single: run-amqp
	@echo "Running integration tests (single_instance suite)..."
	$(PY) -m behave tests/integration --tags @single_instance --stop --no-skipped

integration-test-multi: run-amqp
	@echo "Running integration tests (multi_instance suite)..."
	$(PY) -m behave tests/integration --tags @multi_instance --stop --no-skipped

integration-test-task: run-amqp
	@echo "Running integration tests (task_service suite)..."
	$(PY) -m behave tests/integration --tags @task_service --stop --no-skipped
	@echo "Running integration tests (task_config_service suite)..."
	$(PY) -m behave tests/integration --tags @task_config_service --stop --no-skipped

integration-test-registry: run-amqp
	@echo "Running integration tests (registry suite)..."
	$(PY) -m behave tests/integration --tags @registry --stop --no-skipped

integration-test-service-name: run-amqp
	@echo "Running integration tests (service_name suite)..."
	$(PY) -m behave tests/integration --tags @service_name --stop --no-skipped

integration-test-logging: run-amqp
	@echo "Running integration tests (logging suite)..."
	$(PY) -m behave tests/integration --tags @logging --stop --no-skipped

integration-test-amqp-required: run-amqp
	@echo "Running integration tests (amqp_required suite)..."
	$(PY) -m behave tests/integration --tags @amqp_required --stop --no-skipped

integration-test-amqp-disable: run-amqp
	@echo "Running integration tests (amqp_disable suite)..."
	$(PY) -m behave tests/integration --tags @amqp_disable --stop --no-skipped

integration-test-http-disable: run-amqp
	@echo "Running integration tests (http_disable suite)..."
	$(PY) -m behave tests/integration --tags @http_disable --stop --no-skipped

integration-test-session: run-amqp
	@echo "Running integration tests (session suite)..."
	$(PY) -m behave tests/integration --tags @session --stop --no-skipped

integration-test-tag: run-amqp
		@echo "Running integration tests (amqp_required suite)..."
		$(PY) -m behave tests/integration --tags $(TAG) --stop --no-skipped

# EXAMPLES
# -----------------------------------------------------------------------------
# RPC Service
# -----------------------------------------------------------------------------
run-rpc-service: run-amqp
	@echo "Starting RpcService..."
	$(PY) -m kontiki.runner.__main__ examples.rpc.service.RpcService --config examples/common.yaml --config examples/rpc/rpc_service.yaml

run-rpc-example:
	@echo "Running RPC example..."
	$(PY) -m examples.rpc.rpc_example

# Note: Launch twice (two terminals) and run-registry, then
# run-rpc-instance-example: list_instances then whoami on each id.
# Each reply must match the targeted id (check both service panes).
run-rpc-instance-example:
	@echo "Running targeted RPC example..."
	$(PY) -m examples.rpc.instance_example

# Typed RPC contracts exported on the registry catalog.
# Needs: make run-amqp, make run-registry, make run-rpc-contracts-service
run-rpc-contracts-service: run-amqp
	@echo "Starting ContractsExampleService..."
	$(PY) -m kontiki.runner.__main__ examples.rpc.contracts.service.ContractsExampleService --config examples/common.yaml

run-rpc-contracts-inspect:
	@echo "Inspecting ContractsExampleService entrypoints via ServiceRegistry..."
	$(PY) -m examples.rpc.contracts.inspect_registry

# Declared RPC client errors (@rpc(errors=[…])).
# Needs: make run-amqp, make run-rpc-client-errors-service
run-rpc-client-errors-service: run-amqp
	@echo "Starting ClientErrorsExampleService..."
	$(PY) -m kontiki.runner.__main__ examples.rpc.client_errors.service.ClientErrorsExampleService --config examples/common.yaml

run-rpc-client-errors-example:
	@echo "Running RPC client-errors example..."
	$(PY) -m examples.rpc.client_errors.client_example

# -----------------------------------------------------------------------------
# Task Service
# -----------------------------------------------------------------------------
run-task-service: run-amqp
	@echo "Starting TaskService..."
	$(PY) -m kontiki.runner.__main__ examples.task.service.TaskService --config examples/common.yaml

# -----------------------------------------------------------------------------
# Session Service
# -----------------------------------------------------------------------------
# Note: Launch twice (two terminals) then run-session-example: the loop of
# publishes for one session must all land on a single pane (instance pin).
run-session-service: run-amqp
	@echo "Starting SessionService..."
	$(PY) -m kontiki.runner.__main__ examples.events.session.service.SessionService --config examples/common.yaml

run-session-example:
	@echo "Running session example..."
	$(PY) -m examples.events.session.session_example

# -----------------------------------------------------------------------------
# Simple events
# -----------------------------------------------------------------------------
run-simple-events-service: run-amqp
	@echo "Starting SimpleEventService..."
	$(PY) -m kontiki.runner.__main__ examples.events.simple.service.SimpleEventService --config examples/common.yaml --config examples/events/simple/event_service.yaml

run-simple-events-example:
	@echo "Running simple events example..."
	$(PY) -m examples.events.simple.simple_example

# -----------------------------------------------------------------------------
# Broadcast events
# -----------------------------------------------------------------------------
# Note: To be launched twice to observe per-instance vs per-service behaviour.
run-broadcast-service: run-amqp
	@echo "Starting BroadcastService..."
	$(PY) -m kontiki.runner.__main__ examples.events.broadcast.service.BroadcastService --config examples/common.yaml

run-broadcast-example:
	@echo "Running broadcast example..."
	$(PY) -m examples.events.broadcast.broadcast_example

# -----------------------------------------------------------------------------
# Serialization events
# -----------------------------------------------------------------------------
run-serialization-service: run-amqp
	@echo "Starting SerializationService..."
	$(PY) -m kontiki.runner.__main__ examples.events.serialization.service.SerializationService --config examples/common.yaml

run-serialization-example:
	@echo "Running serialization example..."
	$(PY) -m examples.events.serialization.serialization_example

# -----------------------------------------------------------------------------
# Registry
# -----------------------------------------------------------------------------
run-registry: run-amqp
	@echo "Starting Kontiki registry..."
	poetry run kontiki_registry --config examples/registry/config.yaml --config examples/common.yaml

run-registry-service: run-amqp
	@echo "Starting RegistryExampleService..."
	$(PY) -m kontiki.runner.__main__ examples.registry.service.RegistryExampleService --config examples/common.yaml

run-registry-client:
	@echo "Running registry example client..."
	$(PY) -m examples.registry.client

# -----------------------------------------------------------------------------
# Heartbeat (Degraded state)
# Run also run-registry to start the registry to look at the degraded state of the service.
# -----------------------------------------------------------------------------
run-heartbeat-service: run-amqp
	@echo "Starting HeartbeatExampleService..."
	$(PY) -m kontiki.runner.__main__ examples.heartbeat.service.HeartbeatExampleService --config examples/common.yaml --config examples/heartbeat/heartbeat_example.yaml

run-heartbeat-example:
	@echo "Running heartbeat example..."
	$(PY) -m examples.heartbeat.heartbeat_example

# -----------------------------------------------------------------------------
# HTTP (simple)
# -----------------------------------------------------------------------------
run-http-service: run-amqp
	@echo "Starting SimpleHttpService..."
	$(PY) -m kontiki.runner.__main__ examples.http.simple.service.SimpleHttpService --config examples/common.yaml --config examples/http/simple/http_example.yaml

run-http-example:
	@echo "Calling SimpleHttpService endpoints..."
	@echo "GET /health"
	curl -s http://localhost:8080/health | jq .
	@echo ""
	@echo "GET /ping (path from config)"
	curl -s http://localhost:8080/ping | jq .
	@echo ""
	@echo "POST /echo"
	curl -s -X POST http://localhost:8080/echo -H "Content-Type: application/json" -d '{"message": "Hello from HTTP example"}' | jq .
	@echo ""
	@echo "GET /fail (should return HTTP 400)"
	curl -s http://localhost:8080/fail | jq .
	curl -s -o /dev/null -w "HTTP status: %{http_code}\n" http://localhost:8080/fail

# -----------------------------------------------------------------------------
# AMQP
# -----------------------------------------------------------------------------
run-amqp:
	@case "$(BROKER)" in rabbitmq|lavinmq) ;; *) echo "BROKER must be rabbitmq or lavinmq (got $(BROKER))" >&2; exit 1 ;; esac
	docker compose -f docker-compose.dev.yaml --profile lavinmq stop $(if $(filter lavinmq,$(BROKER)),rabbitmq,lavinmq)
	docker compose -f docker-compose.dev.yaml --profile lavinmq up -d --wait --wait-timeout 60 $(BROKER)

down-amqp:
	docker compose -f docker-compose.dev.yaml --profile lavinmq down

# Publish the registry image. One tag per push, so Actions runs one workflow.
# make publish-kontiki-registry VERSION=2.3.2
define publish_image
	@test -n "$(VERSION)" || { echo "VERSION is required, e.g. make $@ VERSION=2.3.2" >&2; exit 1; }
	@printf '%s' "$(VERSION)" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$$' || { echo "VERSION must be x.y.z, got: $(VERSION)" >&2; exit 1; }
	git tag $(1)/$(VERSION)
	git push origin $(1)/$(VERSION)
endef

publish-kontiki-registry:
	$(call publish_image,kontiki-registry)

import json
import time

from behave import given, then, when

from kontiki.messaging.publisher.rpc import RpcError

READY_TIMEOUT_SECONDS = 20
EVENT_TIMEOUT_SECONDS = 10
POLL_SECONDS = 0.2


def _load_payload(context):
    return json.loads(context.text)


def _call(context, service_name, method_name, instance_id=None, **kwargs):
    return context.runner.call(
        service_name, method_name, instance_id=instance_id, **kwargs
    )


def _events(context, service_name, instance_id):
    return _call(context, service_name, "session_events", instance_id=instance_id)


def _ready_instances(context):
    events = context.manager.get_events(
        "SessionReadyListener",
        wait_for_events=4,
        timeout=READY_TIMEOUT_SECONDS,
    )
    callers = []
    peers = []
    for event in events:
        instance_id = event["instance_id"]
        if event["service_name"] == "session-caller" and instance_id not in callers:
            callers.append(instance_id)
        if event["service_name"] == "session-peer" and instance_id not in peers:
            peers.append(instance_id)
    if len(callers) != 2 or len(peers) != 2:
        raise AssertionError(
            "Expected 2 session-caller and 2 session-peer instances, "
            f"got callers={callers} peers={peers} from {events}"
        )
    return callers, peers


def _other(instance_ids, instance_id):
    others = [candidate for candidate in instance_ids if candidate != instance_id]
    if len(others) != 1:
        raise AssertionError(
            f"Expected one other instance besides {instance_id}, got {instance_ids}"
        )
    return others[0]


def _wait_until(predicate, timeout, description):
    deadline = time.time() + timeout
    while time.time() < deadline:
        found = predicate()
        if found is not None:
            return found
        time.sleep(POLL_SECONDS)
    raise AssertionError(description)


def _payload_on(context, service_name, instance_id, payload):
    return payload in _events(context, service_name, instance_id)


@given("two instances of session-caller and two instances of session-peer are running")
def step_session_services_running(context):
    callers, peers = _ready_instances(context)
    context.session_caller_ids = callers
    context.session_peer_ids = peers
    context.session_caller_id = None
    context.session_peer_id = None
    for instance_id in callers:
        _call(
            context,
            "session-caller",
            "clear_session_events",
            instance_id=instance_id,
        )
    for instance_id in peers:
        _call(context, "session-peer", "clear_session_events", instance_id=instance_id)


@when(
    "session-caller opens a session to session-peer and publishes "
    "the {event_type} event with the following payload"
)
def step_open_and_publish(context, event_type):
    if event_type != "work.step":
        raise AssertionError(f"session-caller publishes work.step, got {event_type}")
    context.session_caller_id = _call(
        context, "session-caller", "open_and_publish", payload=_load_payload(context)
    )
    context.session_peer_id = None


@when(
    "session-caller publishes the {event_type} event on the same session "
    "with the following payload"
)
def step_publish_on_session(context, event_type):
    if event_type != "work.step":
        raise AssertionError(f"session-caller publishes work.step, got {event_type}")
    _call(
        context,
        "session-caller",
        "publish_on_session",
        instance_id=context.session_caller_id,
        payload=_load_payload(context),
    )


@then(
    "the session-peer instance in the session receives the session event "
    "{event_type} with the following payload"
)
def step_peer_in_session_receives(context, event_type):
    payload = _load_payload(context)
    if context.session_peer_id is None:

        def find_peer():
            matches = [
                instance_id
                for instance_id in context.session_peer_ids
                if _payload_on(context, "session-peer", instance_id, payload)
            ]
            if len(matches) > 1:
                raise AssertionError(
                    f"Both session-peer instances received {event_type} {payload}"
                )
            if len(matches) == 1:
                return matches[0]
            return None

        context.session_peer_id = _wait_until(
            find_peer,
            EVENT_TIMEOUT_SECONDS,
            f"No session-peer instance received {event_type} {payload}",
        )
        return
    _wait_until(
        lambda: (
            context.session_peer_id
            if _payload_on(context, "session-peer", context.session_peer_id, payload)
            else None
        ),
        EVENT_TIMEOUT_SECONDS,
        (
            f"session-peer {context.session_peer_id} did not receive "
            f"{event_type} {payload}. "
            f"Actual: {_events(context, 'session-peer', context.session_peer_id)}"
        ),
    )


@then(
    "the session-peer instance outside the session receives "
    "no session event {event_type}"
)
def step_peer_outside_receives_none(context, event_type):
    outside = _other(context.session_peer_ids, context.session_peer_id)
    actual = _events(context, "session-peer", outside)
    assert actual == [], (
        f"session-peer {outside} received {event_type}.\n"
        f"Actual:\n{json.dumps(actual, indent=2)}"
    )


@then(
    "the session-caller instance that opened the session receives "
    "the session event {event_type} with the following payload"
)
def step_opener_receives(context, event_type):
    payload = _load_payload(context)
    _wait_until(
        lambda: (
            context.session_caller_id
            if _payload_on(
                context, "session-caller", context.session_caller_id, payload
            )
            else None
        ),
        EVENT_TIMEOUT_SECONDS,
        (
            f"session-caller {context.session_caller_id} did not receive "
            f"{event_type} {payload}. Actual: "
            f"{_events(context, 'session-caller', context.session_caller_id)}"
        ),
    )


@then("the other session-caller instance receives no session event {event_type}")
def step_other_caller_receives_none(context, event_type):
    other = _other(context.session_caller_ids, context.session_caller_id)
    actual = _events(context, "session-caller", other)
    assert actual == [], (
        f"session-caller {other} received {event_type}.\n"
        f"Actual:\n{json.dumps(actual, indent=2)}"
    )


@when("session-caller gets the current session outside a session event")
def step_get_session_outside(context):
    try:
        context.result = _call(context, "session-caller", "get_current_session")
        context.code = None
        context.message = None
    except RpcError as error:
        context.result = None
        context.code = error.code
        context.message = error.message


@then("session-caller should return the error")
def step_session_caller_error(context):
    expected = json.loads(context.text)
    assert context.result is None
    assert context.code == expected["code"]
    assert context.message == expected["message"]

from unittest.mock import AsyncMock, MagicMock

import pytest

from kontiki.messaging.consumer.core import WorkInFlight
from kontiki.messaging.consumer.event import OnEventTask
from kontiki.messaging.publisher.messenger import Messenger
from kontiki.messaging.publisher.session import EventSession
from kontiki.runtime.handler_scope import enter_handler_scope, reset_handler_scope


@pytest.mark.asyncio
async def test_event_session_publish_builds_routing_key_and_headers():
    messenger = AsyncMock()
    session = EventSession(
        messenger, service_name="ServiceA", instance_id="inst-1", session_id="sess-42"
    )

    payload = {"foo": "bar"}
    extra = {"x-header": "value"}

    await session.publish("my_event", payload, extra_headers=extra)

    messenger.publish.assert_awaited_once()
    call = messenger.publish.call_args
    event_type, obj = call.args

    # Routing key must be suffixed with the instance id.
    assert event_type == "my_event.inst-1"
    assert obj == payload

    # User headers are preserved and the session id is passed explicitly.
    assert call.kwargs["extra_headers"] == {"x-header": "value"}
    assert call.kwargs["session_id"] == "sess-42"


@pytest.mark.asyncio
async def test_event_session_publish_without_extra_headers():
    messenger = AsyncMock()
    session = EventSession(
        messenger, service_name="ServiceA", instance_id=123, session_id=999
    )

    await session.publish("evt", {"foo": "bar"})

    messenger.publish.assert_awaited_once()
    call = messenger.publish.call_args

    # instance_id and session_id are cast to str
    assert call.args[0] == "evt.123"
    assert call.kwargs["session_id"] == "999"


@pytest.mark.asyncio
async def test_event_session_publish_forwards_flow_id():
    messenger = AsyncMock()
    session = EventSession(
        messenger, service_name="ServiceA", instance_id="inst-1", session_id="sess-42"
    )

    await session.publish("my_event", {"foo": "bar"}, flow_id="custom-flow")

    messenger.publish.assert_awaited_once()
    assert messenger.publish.call_args.kwargs["flow_id"] == "custom-flow"


@pytest.mark.asyncio
async def test_event_session_publish_rejects_reserved_header():
    messenger = AsyncMock()
    session = EventSession(
        messenger, service_name="ServiceA", instance_id="inst-1", session_id="sess-42"
    )

    with pytest.raises(ValueError):
        await session.publish(
            "my_event", {"foo": "bar"}, extra_headers={"service_name": "spoofed"}
        )

    messenger.publish.assert_not_awaited()


def test_get_session_returns_the_sender_of_the_current_session_event():
    scope = enter_handler_scope(
        "event",
        "work.step",
        headers={
            "session_id": "sess-42",
            "service_name": "ServiceA",
            "instance_id": "inst-a",
        },
        in_session=True,
    )
    try:
        session = Messenger().get_session()
    finally:
        reset_handler_scope(scope)

    assert session.service_name == "ServiceA"
    assert session.instance_id == "inst-a"
    assert session.session_id == "sess-42"


def test_get_session_fails_outside_a_session_event():
    with pytest.raises(RuntimeError):
        Messenger().get_session()

    scope = enter_handler_scope(
        "event",
        "work.step",
        headers={
            "session_id": "sess-42",
            "service_name": "ServiceA",
            "instance_id": "inst-a",
        },
    )
    try:
        with pytest.raises(RuntimeError):
            Messenger().get_session()
    finally:
        reset_handler_scope(scope)


@pytest.mark.asyncio
async def test_session_event_handler_can_get_session_without_headers():
    container = MagicMock()
    container.amqp_consumer.work_in_flight = WorkInFlight()

    seen = {}

    async def on_step(payload):
        session = Messenger().get_session()
        seen["payload"] = payload
        seen["service_name"] = session.service_name
        seen["instance_id"] = session.instance_id
        seen["session_id"] = session.session_id

    message = MagicMock()
    message.headers = {
        "session_id": "sess-7",
        "service_name": "ServiceA",
        "instance_id": "inst-a",
    }
    message.redelivered = False
    message.body = b"{}"
    message.process = MagicMock()
    message.process.return_value.__aenter__ = AsyncMock(return_value=None)
    message.process.return_value.__aexit__ = AsyncMock(return_value=False)

    serializer = MagicMock()
    serializer.loads.return_value = {"ref": "run-1"}

    task = OnEventTask(
        event_type="work.step",
        task=on_step,
        queue=MagicMock(),
        serializer=serializer,
        include_headers=False,
        container=container,
        in_session=True,
    )

    await task._consume_message(message)

    assert seen == {
        "payload": {"ref": "run-1"},
        "service_name": "ServiceA",
        "instance_id": "inst-a",
        "session_id": "sess-7",
    }
    with pytest.raises(RuntimeError):
        Messenger().get_session()

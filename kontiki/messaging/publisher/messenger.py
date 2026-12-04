import asyncio
import socket
import uuid
from datetime import datetime, timezone

from aio_pika import Message, connect_robust
from aio_pika.exceptions import ChannelInvalidStateError

from kontiki.configuration.parameter import get_kontiki_parameter
from kontiki.delegate import ServiceDelegate
from kontiki.messaging.common import (
    AMQP_DEFAULT_URL,
    DELIVERY_MODE_PERSISTENT,
    EVENT_EXCHANGE,
    KONTIKI_SESSION_OPEN_RPC,
    create_tls_context,
    declare_event_exchange,
    declare_rpc_exchange,
    get_amqp_url,
    get_rpc_timeout,
    is_amqp_required,
)
from kontiki.messaging.flow import apply_outbound_flow_id, apply_outbound_hop_headers
from kontiki.messaging.publisher.rpc import (
    RpcClientError,
    RpcServerError,
    RpcTimeoutError,
    require_instance_id,
)
from kontiki.messaging.publisher.session import EventSession
from kontiki.messaging.rpc import RpcErrorType, RpcReturn
from kontiki.messaging.serialization import Serializer
from kontiki.runtime.handler_scope import current_handler_context
from kontiki.utils import KONTIKI, log, setup_logger, validate_extra_headers


class AmqpDisconnectedError(Exception):
    def __init__(self):
        super().__init__("AMQP is not connected.")


class Messenger(ServiceDelegate):
    def __init__(
        self,
        amqp_url=AMQP_DEFAULT_URL,
        event_exchange=EVENT_EXCHANGE,
        standalone=False,
        client_name="client",
    ):
        super().__init__()
        self.connection = None
        self.channel = None
        self.futures = {}
        self._response_models = {}
        self.callback_queue = None
        self._callback_consumer_tag = None
        self.event_exchange_name = event_exchange
        self.serializer = None
        self.amqp_url = amqp_url
        self.standalone = standalone
        self._reconnecting = False
        self._started = False
        self._needs_reconnect = False

        # Identification differs between standalone and container-attached modes.
        if self.standalone:
            base_name = client_name
            if not base_name.startswith(f"{KONTIKI}-standalone-"):
                base_name = f"{KONTIKI}-standalone-{base_name}"
            self.service_name = base_name
            # Give each standalone client a stable instance id if not provided
            self.instance_id = str(uuid.uuid4())

    async def _setup(self, config):
        amqp_url = get_amqp_url(config, self.amqp_url)

        # Create SSL context if configured.
        tls_ctx = create_tls_context(config)

        self.connection = await connect_robust(
            amqp_url, ssl_context=tls_ctx, fail_fast=self._fail_fast()
        )
        self.channel = await self.connection.channel(publisher_confirms=True)
        # Create exchanges for async and sync communications
        self.event_exchange = await declare_event_exchange(
            self.channel, self.event_exchange_name
        )
        self.rpc_exchange = await declare_rpc_exchange(self.channel)
        # Declare shared callback queue and a single consumer for all RPC replies
        self.callback_queue = await self.channel.declare_queue(
            exclusive=True, auto_delete=True
        )
        self._callback_consumer_tag = await self.callback_queue.consume(
            self._on_response
        )
        # Sets serializer
        self.serializer = Serializer(config)
        # Cache RPC timeout from config (works both in container and standalone)
        self._rpc_timeout = get_rpc_timeout(config)

    async def setup(self):
        if self._started:
            return
        if self.standalone:
            if not log.hasHandlers():
                setup_logger()
            await self._setup({KONTIKI: {"amqp": {"url": self.amqp_url}}})
        else:
            await self._setup(self.container.config)
        self._started = True
        self._needs_reconnect = False

    def _fail_fast(self):
        if self.container is None:
            return True
        return is_amqp_required(self.container.config)

    def _require_amqp(self):
        if not self._started:
            raise AmqpDisconnectedError()

    async def _ensure_amqp(self):
        shutting_down = self.container and self.container.shutting_down
        if (
            not self._started
            and self._needs_reconnect
            and not self._reconnecting
            and not shutting_down
        ):
            await self.reconnect()
        self._require_amqp()

    async def start(self):
        # Alias for standalone clients: start/stop feels more natural than setup/stop.
        await self.setup()

    async def __aenter__(self):
        await self.start()
        return self

    async def __aexit__(self, exc_type, exc, tb):
        await self.stop()
        return False

    async def stop(self):
        if self.connection:
            await self.connection.close()
            log.debug("AMQP Event Dispatcher connection closed.")
        self.connection = None
        self.channel = None
        self.callback_queue = None
        self._callback_consumer_tag = None
        self.futures = {}
        self._response_models = {}
        self._started = False
        self._needs_reconnect = False

    async def _on_response(self, message):
        # Ack every delivered reply, including unknown / post-timeout correlation ids.
        async with message.process():
            cid = message.correlation_id
            if cid in self.futures:
                future = self.futures.pop(cid)
                if not future.done():
                    try:
                        response = self.serializer.loads(message.body)
                        future.set_result(response)
                        log.debug(
                            "Response received for correlation_id=%s: %s",
                            cid,
                            response,
                        )
                    except Exception as e:
                        future.set_exception(e)
                        log.error("Error processing response: %s", e)
                else:
                    log.warning("Response for %s already handled.", cid)
            else:
                log.warning("Unknown correlation_id: %s", cid)

    async def publish(
        self,
        event_type,
        obj,
        reply_to=None,
        extra_headers=None,
        flow_id=None,
        session_id=None,
    ):
        await self._ensure_amqp()
        if extra_headers is None:
            extra_headers = {}
        validate_extra_headers(extra_headers)

        event_headers = {
            "event_type": event_type,
            # reply_to is kept for advanced/legacy AMQP usage.
            # Normal Kontiki flows should prefer call() for request/reply.
            "reply_to": reply_to,
        }
        if session_id is not None:
            event_headers["session_id"] = session_id
        headers = self.get_service_headers() | event_headers | extra_headers
        apply_outbound_flow_id(headers, flow_id=flow_id, extra_headers=extra_headers)
        apply_outbound_hop_headers(headers)
        message = self.serializer.dumps(obj)

        try:
            await self.event_exchange.publish(
                Message(
                    body=message,
                    headers=headers,
                    delivery_mode=DELIVERY_MODE_PERSISTENT,
                ),
                routing_key=event_type,
            )
        except ChannelInvalidStateError:
            if not self._fail_fast():
                raise AmqpDisconnectedError()
            log.info("Channel is in an invalid state. Attempting to reconnect...")
            await self.reconnect()
            await self.event_exchange.publish(
                Message(
                    body=message,
                    headers=headers,
                    delivery_mode=DELIVERY_MODE_PERSISTENT,
                ),
                routing_key=event_type,
            )

        log.debug("Event published: %s -> %s", event_type, message)

    async def call(
        self,
        service_name,
        method_name,
        /,
        *args,
        extra_headers=None,
        flow_id=None,
        instance_id=None,
        response_model=None,
        **kwargs,
    ):
        await self._ensure_amqp()
        instance_id = require_instance_id(instance_id)
        cid = str(uuid.uuid4())
        loop = asyncio.get_running_loop()

        # Create a future to wait for the response
        future = loop.create_future()
        self.futures[cid] = future
        self._response_models[cid] = response_model

        if extra_headers is None:
            extra_headers = {}
        validate_extra_headers(extra_headers)
        remote_headers = {"remote_method": method_name}
        headers = self.get_service_headers() | remote_headers | extra_headers
        apply_outbound_flow_id(headers, flow_id=flow_id, extra_headers=extra_headers)
        apply_outbound_hop_headers(headers, rpc_service=service_name)

        routing_key = f"{service_name}.{method_name}"
        if instance_id is not None:
            routing_key = f"{routing_key}.{instance_id}"
        request_body = self.serializer.dumps({"args": args, "kwargs": kwargs})

        async def publish_request():
            request_message = Message(
                body=request_body,
                correlation_id=cid,
                reply_to=self.callback_queue.name,
                headers=headers,
                delivery_mode=DELIVERY_MODE_PERSISTENT,
            )
            log.debug("Call: %s(args=%s, kwargs=%s)", method_name, args, kwargs)
            await self.rpc_exchange.publish(request_message, routing_key=routing_key)

        try:
            await publish_request()
        except ChannelInvalidStateError:
            if not self._fail_fast():
                raise AmqpDisconnectedError()
            log.info("Channel is in an invalid state. Attempting to reconnect...")
            await self.reconnect()
            await publish_request()

        try:
            # Wait for the response with a timeout
            response = await asyncio.wait_for(future, timeout=self._rpc_timeout)
        except asyncio.TimeoutError:
            # Cleanup future on timeout
            if cid in self.futures:
                del self.futures[cid]
            if cid in self._response_models:
                del self._response_models[cid]
            raise RpcTimeoutError(method_name)

        # Get response_model if provided for this call
        response_model = self._response_models.pop(cid, None)

        if isinstance(response, RpcReturn):
            # Reconstruct result if response_model is provided and it's a success
            if (
                response.success
                and response_model is not None
                and isinstance(response.result, dict)
            ):
                response = RpcReturn(
                    success=True,
                    result=response_model(**response.result),
                    message=response.message,
                    error_type=response.error_type,
                    error_code=response.error_code,
                )

            if response.success:
                return response.result

            if response.error_type == RpcErrorType.CLIENT:
                raise RpcClientError(method_name, response.error_code, response.message)
            else:
                raise RpcServerError(method_name, response.error_code, response.message)

        return response

    async def open_session(self, service_name=None, *, peer=None):
        # Open an event session with a given service.
        # service_name= for fixed identities; peer= → kontiki.peers.<peer>.
        if service_name is not None and peer is not None:
            raise ValueError("open_session(): pass service_name or peer, not both")
        if peer is not None:
            if not isinstance(peer, str) or not peer:
                raise ValueError(
                    f"open_session(): peer must be a non-empty string, got {peer!r}"
                )
            if self.container is None:
                raise RuntimeError(
                    f"open_session(peer={peer!r}) requires a messenger "
                    "bound to a service container"
                )
            resolved = get_kontiki_parameter(self.container.config, f"peers.{peer}")
            if not isinstance(resolved, str) or not resolved:
                raise ValueError(
                    f"kontiki.peers.{peer} must be a non-empty string, "
                    f"got {resolved!r}"
                )
            service_name = resolved
        elif service_name is None:
            raise ValueError("open_session(): pass service_name or peer")
        instance_id, session_id = await self.call(
            service_name, KONTIKI_SESSION_OPEN_RPC
        )
        return EventSession(self, service_name, instance_id, session_id)

    def get_session(self):
        # Continue the session of the event being handled. No RPC: the
        # session id and the sender identity are already on that message.
        ctx = current_handler_context()
        if (
            ctx is None
            or not ctx.session_id
            or not ctx.sender_service_name
            or not ctx.sender_instance_id
        ):
            raise RuntimeError(
                "get_session() requires the current handler to be a session event"
            )
        return EventSession(
            self,
            ctx.sender_service_name,
            ctx.sender_instance_id,
            ctx.session_id,
        )

    async def reconnect(self):
        if self.container and self.container.shutting_down:
            log.info("Shutdown in progress; skipping AMQP reconnect.")
            return
        if self._reconnecting:
            return
        self._reconnecting = True
        try:
            log.info("Reconnecting to AMQP server...")
            if self.connection:
                await self.connection.close()
            self.connection = None
            self.channel = None
            self.callback_queue = None
            self._callback_consumer_tag = None
            self._started = False
            self._needs_reconnect = True
            await self.setup()
            log.info("Reconnected successfully.")
        finally:
            self._reconnecting = False

    def get_service_headers(self):
        now_utc_iso = datetime.now(timezone.utc).isoformat()
        if self.container:
            return {
                "service_name": self.container.service_name,
                "instance_id": str(self.container.instance_id),
                "host": self.container.host,
                "timestamp": now_utc_iso,
            }
        return {
            "service_name": self.service_name,
            "instance_id": self.instance_id,
            "host": socket.gethostname(),
            "timestamp": now_utc_iso,
        }

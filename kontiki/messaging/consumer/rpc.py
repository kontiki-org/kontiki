import asyncio
import inspect
from typing import get_type_hints

from aio_pika import Message
from pydantic import ValidationError

from kontiki.messaging.reconstruct import reconstruct
from kontiki.messaging.rpc import RpcErrorType, RpcReturn
from kontiki.runtime.handler_scope import enter_handler_scope, reset_handler_scope
from kontiki.utils import log


RESERVED_RPC_ERROR_CODES = frozenset(
    {"INVALID_ARGUMENT", "INTERNAL_ERROR", "RPC_TIMEOUT"}
)


def rpc(_func=None, *, include_headers=False, errors=None):
    def check_declared_errors(name, declared):
        codes = set()
        for error_cls in declared:
            if not (inspect.isclass(error_cls) and issubclass(error_cls, Exception)):
                raise TypeError(
                    f"@rpc {name}: errors entry {error_cls!r} is not an "
                    "Exception class"
                )
            code = error_cls.code
            if not isinstance(code, str) or not code:
                raise TypeError(
                    f"@rpc {name}: {error_cls.__name__} must define a non-empty "
                    "string class attribute 'code'"
                )
            if code in RESERVED_RPC_ERROR_CODES:
                raise ValueError(
                    f"@rpc {name}: {error_cls.__name__}.code {code!r} is reserved "
                    "by the framework"
                )
            if code in codes:
                raise ValueError(f"@rpc {name}: duplicate error code {code!r}")
            codes.add(code)

    def decorator(handler):
        declared = None
        if errors is not None:
            declared = tuple(errors)
            check_declared_errors(handler.__name__, declared)
        handler._rpc_endpoint = {
            "name": handler.__name__,
            "include_headers": include_headers,
            "errors": declared,
        }
        return handler

    if _func is None:
        return decorator
    return decorator(_func)


def rpc_error(error_code: str, msg: str):
    return RpcReturn(
        success=False,
        message=msg,
        error_type=RpcErrorType.CLIENT,
        error_code=error_code,
    )


def _as_rpc_return(response_data):
    if not isinstance(response_data, RpcReturn):
        response_data = RpcReturn(success=True, result=response_data)
    if response_data is None:
        return RpcReturn(success=True, result="")
    return response_data


class RpcTask:
    def __init__(
        self,
        name,
        task,
        container,
        reply_exchange,
        queue,
        serializer,
        include_headers,
        errors=None,
    ):
        self.container = container
        self.task = task
        self.reply_exchange = reply_exchange
        self.queue = queue
        self.futures = {}
        self.name = name
        self.serializer = serializer
        self.include_headers = include_headers
        self.errors = errors
        self.error_codes = None
        if errors is not None:
            self.error_codes = frozenset(error_cls.code for error_cls in errors)
        self._consumer_tag = None

    async def stop_accepting(self):
        if self._consumer_tag:
            await self.queue.cancel(self._consumer_tag)
            self._consumer_tag = None

    async def run(self):
        async def handle_rpc(message):
            if self.container.shutting_down:
                await message.nack(requeue=True)
                return

            handler_task = asyncio.create_task(self._handle_rpc(message))
            self.container.amqp_consumer.register_handler_task(handler_task)
            try:
                await handler_task
            finally:
                self.container.amqp_consumer.unregister_handler_task(handler_task)

        self._consumer_tag = await self.queue.consume(handle_rpc)

    def _reconstruct_rpc_args(self, args, kwargs, handler):
        sig = inspect.signature(handler)
        type_hints = get_type_hints(handler)
        params = list(sig.parameters.items())

        new_args = []
        for i, param_value in enumerate(args):
            if i + 1 >= len(params):
                new_args.append(param_value)
                continue
            param_name, _param = params[i + 1]
            if param_name in ("self", "container", "_headers"):
                new_args.append(param_value)
                continue
            if param_name in type_hints:
                param_value = reconstruct(type_hints[param_name], param_value)
            new_args.append(param_value)

        new_kwargs = {}
        for name, value in kwargs.items():
            if name in ("self", "container", "_headers"):
                new_kwargs[name] = value
                continue
            if name in type_hints:
                value = reconstruct(type_hints[name], value)
            new_kwargs[name] = value

        return new_args, new_kwargs

    def _declared_error(self, exception):
        if self.errors is None:
            return None
        for cls in type(exception).__mro__:
            if cls in self.errors:
                return cls
        return None

    async def _gate_client_error(self, response_data):
        if self.error_codes is None:
            return response_data
        if response_data.error_type != RpcErrorType.CLIENT:
            return response_data
        code = response_data.error_code
        if code == "INVALID_ARGUMENT" or code in self.error_codes:
            return response_data
        violation = RuntimeError(f"Undeclared RPC client error code {code}")
        log.error("RPC method %s: %s", self.name, violation)
        await self.container.report_uncaught_exception(violation)
        return RpcReturn(
            success=False,
            message=str(violation),
            error_type=RpcErrorType.SERVER,
            error_code="INTERNAL_ERROR",
        )

    async def _publish_reply(self, message, cid, response_data):
        if not message.reply_to:
            return
        serialized = self.serializer.dumps(response_data)
        log.debug("Reply %s to %s", serialized, message.reply_to)
        response_message = Message(body=serialized, correlation_id=cid)
        await self.reply_exchange.publish(
            response_message, routing_key=message.reply_to
        )

    async def _handle_rpc(self, message):
        scope = enter_handler_scope(
            "rpc",
            self.name,
            headers=message.headers,
            work_in_flight=self.container.amqp_consumer.work_in_flight,
        )
        try:
            async with message.process(requeue=True):
                cid = message.correlation_id
                log.debug("Message received for correlation_id=%s", cid)
                if cid in self.futures:
                    log.error("Duplicate message (%s)", cid)
                    return

                self.futures[cid] = True
                reply_sent = False

                try:
                    request = self.serializer.loads(message.body)
                    args = request.get("args", [])
                    kwargs = request.get("kwargs", {})
                except Exception as e:
                    log.error("Invalid RPC message format: %s", e)
                    del self.futures[cid]
                    return

                headers = message.headers if self.include_headers else None

                msg = "RPC request received: method=%s args=%s, kwargs=%s"
                log.info(msg, self.name, args, kwargs)

                async def send_reply(response_data):
                    nonlocal reply_sent
                    response_data = await self._gate_client_error(
                        _as_rpc_return(response_data)
                    )
                    try:
                        await self._publish_reply(message, cid, response_data)
                    except Exception as e:
                        log.error("Failed to send response: %s", e)
                    finally:
                        reply_sent = True
                        if cid in self.futures:
                            del self.futures[cid]
                    return response_data

                try:
                    try:
                        args, kwargs = self._reconstruct_rpc_args(
                            args, kwargs, self.task
                        )
                    except ValidationError:
                        log.warning("Invalid RPC arguments for method %s", self.name)
                        await send_reply(
                            rpc_error("INVALID_ARGUMENT", "Invalid argument")
                        )
                        return

                    if headers:
                        invoked = self.task(
                            self.container, *args, **kwargs, _headers=headers
                        )
                    else:
                        invoked = self.task(self.container, *args, **kwargs)

                    if inspect.isasyncgen(invoked):
                        try:
                            response_data = await invoked.__anext__()
                        except StopAsyncIteration:
                            raise RuntimeError(
                                f"RPC method {self.name} yielded no response"
                            )

                        rpc_return = await send_reply(response_data)
                        if not rpc_return.success:
                            await invoked.aclose()
                            return

                        try:
                            await invoked.__anext__()
                        except StopAsyncIteration:
                            return

                        await invoked.aclose()
                        raise RuntimeError(
                            f"RPC method {self.name} yielded more than once"
                        )

                    if inspect.iscoroutine(invoked):
                        response_data = await invoked
                    else:
                        response_data = invoked
                    await send_reply(response_data)

                except Exception as e:
                    declared = None if reply_sent else self._declared_error(e)
                    if declared is not None:
                        log.warning(
                            "Declared RPC client error in %s: %s [%s]",
                            self.name,
                            e,
                            declared.code,
                        )
                        await send_reply(rpc_error(declared.code, str(e)))
                        return
                    msg = "Error while processing RPC method %s: %s"
                    log.error(msg, self.name, e, exc_info=True)
                    await self.container.report_uncaught_exception(e)
                    if not reply_sent:
                        await send_reply(
                            RpcReturn(
                                success=False,
                                message=str(e),
                                error_type=RpcErrorType.SERVER,
                                error_code="INTERNAL_ERROR",
                            )
                        )
        finally:
            reset_handler_scope(scope)

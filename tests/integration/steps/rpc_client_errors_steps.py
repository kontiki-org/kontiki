import json

from behave import then, use_step_matcher, when
from runtime.process_manager import ServiceProcessManager

from kontiki.messaging.publisher.rpc import RpcClientError, RpcError, RpcServerError

use_step_matcher("re")

SETUP_SERVICE_CLASSES = {
    "RpcErrorsNotExceptionService": (
        "tests.integration.rpc_errors_setup.not_exception."
        "RpcErrorsNotExceptionService"
    ),
    "RpcErrorsMissingCodeService": (
        "tests.integration.rpc_errors_setup.missing_code." "RpcErrorsMissingCodeService"
    ),
    "RpcErrorsDuplicateCodeService": (
        "tests.integration.rpc_errors_setup.duplicate_code."
        "RpcErrorsDuplicateCodeService"
    ),
    "RpcErrorsReservedInvalidArgumentService": (
        "tests.integration.rpc_errors_setup.reserved_invalid_argument."
        "RpcErrorsReservedInvalidArgumentService"
    ),
    "RpcErrorsReservedInternalErrorService": (
        "tests.integration.rpc_errors_setup.reserved_internal_error."
        "RpcErrorsReservedInternalErrorService"
    ),
    "RpcErrorsReservedRpcTimeoutService": (
        "tests.integration.rpc_errors_setup.reserved_rpc_timeout."
        "RpcErrorsReservedRpcTimeoutService"
    ),
}

RPC_ERROR_TYPES = {
    "RpcClientError": RpcClientError,
    "RpcServerError": RpcServerError,
}


def _call_test_rpc(context, rpc_method, **params):
    context.rpc_method = rpc_method
    context.rpc_params = params
    context.rpc_service_name = "TestService"
    context.rpc_error_type = None
    try:
        context.result = context.runner.call("TestService", rpc_method, **params)
        context.code = None
        context.message = None
    except RpcError as e:
        context.rpc_error_type = type(e).__name__
        context.code = e.code
        context.message = e.message
        context.result = None


def _stop_setup_service(context):
    manager = getattr(context, "rpc_client_errors_setup_manager", None)
    if manager is not None:
        manager.stop(timeout=5)
        context.rpc_client_errors_setup_manager = None


@when(r"the (?P<rpc_method>\w+) method raises (?P<exception>\w+) before the yield")
def step_rpc_method_raises_before_yield(context, rpc_method, exception):
    message = context.text.strip() if context.text else ""
    _call_test_rpc(
        context,
        rpc_method,
        action="raise_before",
        exception=exception,
        message=message,
    )


@when(
    r"the (?P<rpc_method>\w+) method yields "
    r'"(?P<yield_value>[^"]+)" then raises (?P<exception>\w+)'
)
def step_rpc_method_yields_then_raises(context, rpc_method, yield_value, exception):
    message = context.text.strip() if context.text else ""
    _call_test_rpc(
        context,
        rpc_method,
        action="raise_after",
        exception=exception,
        message=message,
        yield_value=yield_value,
    )


@when(r"the (?P<rpc_method>\w+) method raises (?P<exception>\w+)(?! before the yield)")
def step_rpc_method_raises(context, rpc_method, exception):
    message = context.text.strip() if context.text else ""
    _call_test_rpc(
        context,
        rpc_method,
        action="raise",
        exception=exception,
        message=message,
    )


@when(r"the (?P<rpc_method>\w+) method returns rpc_error")
def step_rpc_method_returns_rpc_error(context, rpc_method):
    payload = json.loads(context.text.strip())
    _call_test_rpc(
        context,
        rpc_method,
        action="rpc_error",
        error_code=payload["code"],
        message=payload["message"],
    )


@then(r"the call raises (?P<exception>\w+)")
def step_call_raises(context, exception):
    expected = json.loads(context.text.strip())
    expected_type = RPC_ERROR_TYPES[exception]
    assert context.result is None
    assert context.rpc_error_type == expected_type.__name__
    assert context.code == expected["code"]
    assert context.message == expected["message"]


@when(r"I start the (?P<service_name>\w+) with the following configuration")
def step_start_named_setup_service(context, service_name):
    if not context.text or not context.text.strip():
        raise AssertionError("Configuration DocString is required.")
    service_class = SETUP_SERVICE_CLASSES[service_name]
    _stop_setup_service(context)
    config_path = context.log_dir / f"{service_name}.yaml"
    config_path.write_text(context.text.strip() + "\n", encoding="utf-8")
    manager = ServiceProcessManager(
        name=service_name,
        service_class=service_class,
        config_paths=[str(config_path)],
        log_dir=context.log_dir,
    )
    manager.spawn()
    context.rpc_client_errors_setup_manager = manager


use_step_matcher("parse")

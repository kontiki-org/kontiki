import asyncio
from datetime import datetime

from croniter import croniter

from kontiki.configuration.parameter import (
    ConfigParameter,
    ConfigParameterError,
    get_parameter,
)
from kontiki.runtime.handler_scope import enter_handler_scope, reset_handler_scope
from kontiki.utils import log

# -----------------------------------------------------------------------------


class Task:
    def __init__(self, interval, user_task, immediate=True, container=None, cron=None):
        self.interval = interval
        self.cron = cron
        self.user_task = user_task
        self.immediate = immediate
        self.container = container
        self.running = False
        self.timer_loop_task = None
        self._current_iteration = None

    def start(self):
        if self.running:
            log.error("Repeat task already running")
            return

        self.running = True
        self.timer_loop_task = asyncio.create_task(self._run())

    def stop_accepting(self):
        self.running = False

    async def drain(self):
        if self._current_iteration is not None:
            try:
                await self._current_iteration
            except asyncio.CancelledError:
                pass

    async def force_stop(self):
        if self.timer_loop_task and not self.timer_loop_task.done():
            self.timer_loop_task.cancel()
            try:
                await self.timer_loop_task
            except asyncio.CancelledError:
                pass
            self.timer_loop_task = None

        if self._current_iteration is not None and not self._current_iteration.done():
            self._current_iteration.cancel()
            try:
                await self._current_iteration
            except asyncio.CancelledError:
                pass

    def stop(self):
        self.stop_accepting()
        if self.timer_loop_task:
            self.timer_loop_task.cancel()
            self.timer_loop_task = None

    async def _run(self):
        if self.immediate:
            await self._execute_user_task()

        while self.running:
            if self.cron is not None:
                await asyncio.sleep(seconds_until_next_cron(self.cron))
            else:
                await asyncio.sleep(self.interval)
            if not self.running:
                break
            await self._execute_user_task()

    async def _execute_user_task(self):
        self._current_iteration = asyncio.current_task()
        scope = enter_handler_scope("task", self.user_task.__name__)
        try:
            try:
                if asyncio.iscoroutinefunction(self.user_task):
                    await self.user_task()
                else:
                    self.user_task()
            except Exception as e:
                log.error(
                    "Repeat task: Error executing user task: %s", e, exc_info=True
                )
                if self.container is not None:
                    await self.container.report_uncaught_exception(e)
        finally:
            reset_handler_scope(scope)
            self._current_iteration = None


def validate_cron_expression(expr):
    if not isinstance(expr, str) or not expr.strip():
        raise ValueError(
            f"Task cron must be a 5-field crontab expression, got {expr!r}."
        )
    fields = expr.split()
    if len(fields) != 5:
        raise ValueError(
            "Task cron must be a 5-field crontab expression "
            f"(minute hour day month weekday), got {len(fields)} field(s): "
            f"{expr!r}."
        )
    if not croniter.is_valid(expr):
        raise ValueError(f"Invalid crontab expression: {expr!r}.")


def seconds_until_next_cron(cron_expr, now=None):
    if now is None:
        now = datetime.now()
    nxt = croniter(cron_expr, now).get_next(datetime)
    delay = (nxt - now).total_seconds()
    if delay < 0:
        return 0
    return delay


def resolve_task_interval(config, interval):
    if type(interval) in (int, float):
        return interval
    if isinstance(interval, str):
        value = get_parameter(config, interval)
        if type(value) not in (int, float):
            raise TypeError(
                f"Task interval '{interval}' must resolve to a number, "
                f"got {type(value).__name__}."
            )
        return value
    raise TypeError(
        f"Task interval must be a number or config key string, "
        f"got {type(interval).__name__}."
    )


def resolve_task_cron(config, cron, use_config):
    if use_config:
        value = get_parameter(config, cron)
        validate_cron_expression(value)
        return value
    validate_cron_expression(cron)
    return cron


def task_is_enabled(config, enabled_if_present):
    if enabled_if_present is None:
        return True
    return not _config_key_absent(config, enabled_if_present)


def task(
    interval=None,
    immediate=None,
    *,
    cron=None,
    use_config=False,
    enabled_if_present=None,
):
    if interval is not None and cron is not None:
        raise ValueError("task(): 'interval' and 'cron' are mutually exclusive.")
    if interval is None and cron is None:
        raise ValueError("task(): pass interval or cron.")
    if use_config and cron is None:
        raise ValueError("task(): use_config=True only applies to cron.")
    if enabled_if_present is not None and (
        not isinstance(enabled_if_present, str) or not enabled_if_present.strip()
    ):
        raise ValueError(
            "task(): enabled_if_present must be a config key, "
            f"got {enabled_if_present!r}."
        )
    if cron is not None:
        if not isinstance(cron, str) or not cron.strip():
            raise TypeError(
                "Task cron must be a crontab expression or config key string, "
                f"got {cron!r}."
            )
        if not use_config:
            validate_cron_expression(cron)
    elif type(interval) not in (int, float) and not isinstance(interval, str):
        raise TypeError(
            f"Task interval must be a number or config key string, "
            f"got {type(interval).__name__}."
        )

    if immediate is None:
        immediate = cron is None

    def decorator(func):
        func._task_enabled_if_present = enabled_if_present
        if cron is not None:
            func._task_cron = cron
            func._task_use_config = use_config
        else:
            func._task_interval = interval
        func._task_immediate = immediate
        return func

    return decorator


def _config_key_absent(config, path):
    try:
        ConfigParameter(path).get(config)
    except ConfigParameterError:
        return True
    return False

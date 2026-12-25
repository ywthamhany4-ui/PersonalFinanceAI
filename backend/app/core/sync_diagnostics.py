"""Temporary, payload-free diagnostics for correlated sync mutation requests."""

import json
import logging
import re
import time

from sqlalchemy.exc import DBAPIError, IntegrityError, OperationalError, SQLAlchemyError
from starlette.responses import PlainTextResponse

logger = logging.getLogger("uvicorn.error")
_CORRELATION = re.compile(r"[0-9a-f]{32}\Z")


def _database_category(error: Exception) -> str | None:
    if isinstance(error, IntegrityError):
        return "integrity"
    if isinstance(error, OperationalError):
        return "operational"
    if isinstance(error, DBAPIError):
        return "driver"
    if isinstance(error, SQLAlchemyError):
        return "sqlalchemy"
    return None


class SyncDiagnosticsMiddleware:
    def __init__(self, app, prefix: str = "/api/v1"):
        self.app = app
        self.prefix = prefix
        self.route_pattern = re.compile(
            re.escape(prefix) + r"/(transactions|budgets)(/\d+)?\Z"
        )

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http" or scope["method"] not in {"POST", "PATCH", "DELETE"}:
            return await self.app(scope, receive, send)
        match = self.route_pattern.fullmatch(scope["path"])
        headers = dict(scope["headers"])
        correlation = headers.get(b"x-sync-correlation-id", b"").decode("ascii", "ignore")
        if not match or not _CORRELATION.fullmatch(correlation):
            return await self.app(scope, receive, send)

        route = f"{match.group(1)}" + ("/{id}" if match.group(2) else "")
        started = time.monotonic()
        status = 500
        response_started = False
        exception_category = None
        database_category = None

        async def capture(message):
            nonlocal status, response_started
            if message["type"] == "http.response.start":
                status = message["status"]
                response_started = True
            await send(message)

        try:
            await self.app(scope, receive, capture)
        except Exception as error:
            database_category = _database_category(error)
            exception_category = "database" if database_category else "unhandled"
            if response_started:
                raise
            # Match FastAPI's default 500 response without logging exception text,
            # which can contain SQL parameters. No request is retried here.
            await PlainTextResponse("Internal Server Error", status_code=500)(scope, receive, capture)
        finally:
            if exception_category is None and status >= 400:
                exception_category = "http_error"
            event = {
                "event": "sync_request",
                "correlation_id": correlation,
                "method": scope["method"],
                "route": f"{self.prefix}/{route}",
                "status": status,
                "duration_ms": round((time.monotonic() - started) * 1000),
                "exception_category": exception_category,
                "database_category": database_category,
            }
            logger.info("%s", json.dumps(event, separators=(",", ":")))

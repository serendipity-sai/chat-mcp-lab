"""Tests for the MCP server. They run in-process: no Docker, network or LLM needed."""

import asyncio
import json

import httpx
import pytest
from mcp import Client
from starlette.responses import PlainTextResponse

import server


def ask(tool: str, arguments: dict, monkeypatch, status=200, reply=None):
    """Call a tool with a fake read-service. Returns (tool result, requests the service saw)."""
    seen = []

    def read_service(request: httpx.Request) -> httpx.Response:
        seen.append(request)
        return httpx.Response(status, json=reply if reply is not None else {})

    real = httpx.AsyncClient
    monkeypatch.setattr(
        server.httpx, "AsyncClient", lambda **kw: real(transport=httpx.MockTransport(read_service), **kw)
    )

    async def run():
        async with Client(server.mcp) as client:
            return await client.call_tool(tool, arguments)

    return asyncio.run(run()), seen


def test_only_read_only_tools_are_offered():
    async def run():
        async with Client(server.mcp) as client:
            return (await client.list_tools()).tools

    tools = asyncio.run(run())
    assert {t.name for t in tools} == {"get_chat_stats", "read_messages"}
    assert all(t.annotations.read_only_hint for t in tools)


def test_stats_come_from_the_read_service(monkeypatch):
    result, seen = ask("get_chat_stats", {}, monkeypatch, reply={"messages_rows": 4})
    assert json.loads(result.content[0].text) == {"messages_rows": 4}
    assert [(r.method, r.url.path) for r in seen] == [("GET", "/stats")]


def test_filters_are_passed_on(monkeypatch):
    _, seen = ask("read_messages", {"author": "bob", "unread_only": True}, monkeypatch, reply=[])
    assert dict(seen[0].url.params) == {"author": "bob", "unread_only": "true", "limit": "50"}


def test_bad_limit_never_reaches_the_service(monkeypatch):
    result, seen = ask("read_messages", {"limit": 999}, monkeypatch, reply=[])
    assert result.is_error
    assert seen == []


def test_service_failure_is_reported_as_an_error(monkeypatch):
    result, _ = ask("get_chat_stats", {}, monkeypatch, status=500)
    assert result.is_error


@pytest.mark.parametrize(
    ("headers", "status"),
    [({}, 401), ({"Authorization": "Bearer wrong"}, 401), ({"Authorization": "Bearer secret"}, 200)],
)
def test_token_is_required(headers, status):
    app = server.RequireToken(PlainTextResponse("ok"), "secret")

    async def run():
        async with httpx.AsyncClient(transport=httpx.ASGITransport(app), base_url="http://test") as http:
            return await http.get("/mcp", headers=headers)

    assert asyncio.run(run()).status_code == status

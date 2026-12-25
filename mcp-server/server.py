"""MCP server: lets an LLM look at the chat, but not change it.

It is a thin wrapper. Each tool makes one GET request to the Rust read-service.
The docstrings matter: they are what the LLM reads to decide which tool to use.
"""

import hmac
import os
from typing import Annotated, Any

import httpx
import uvicorn
from mcp.server.mcpserver import MCPServer
from mcp.server.transport_security import TransportSecuritySettings
from mcp_types import ToolAnnotations
from pydantic import Field
from starlette.responses import PlainTextResponse

READ_SERVICE_URL = os.environ.get("READ_SERVICE_URL", "http://localhost:8082")
READ_ONLY = ToolAnnotations(read_only_hint=True)

mcp = MCPServer(
    "chat-reader",
    instructions="Read-only access to a small chat app. There are no tools for sending, editing or deleting.",
)


async def get(path: str, params: dict[str, Any] | None = None) -> Any:
    async with httpx.AsyncClient(base_url=READ_SERVICE_URL, timeout=10) as http:
        response = await http.get(path, params=params)
        response.raise_for_status()
        return response.json()


@mcp.tool(annotations=READ_ONLY)
async def get_chat_stats() -> dict[str, Any]:
    """Count things in the chat database.

    Returns the number of SQL rows in each table, how many messages have been read by
    at least one person or by nobody, and sent/read/unread counts for every user.
    Use this for any "how many" question instead of counting messages yourself.
    """
    return await get("/stats")


@mcp.tool(annotations=READ_ONLY)
async def read_messages(
    author: Annotated[str | None, Field(description="Only messages by this user (exact name)")] = None,
    search: Annotated[str | None, Field(description="Only messages containing this text, ignoring case")] = None,
    unread_only: Annotated[bool, Field(description="Only messages that nobody has read yet")] = False,
    limit: Annotated[int, Field(ge=1, le=200, description="Maximum number of messages")] = 50,
) -> list[dict[str, Any]]:
    """Get chat messages, newest first, with author, time and who has read each one.

    Reading messages with this tool does not mark them as read.
    """
    params = {"author": author, "search": search, "unread_only": str(unread_only).lower(), "limit": limit}
    return await get("/messages", {k: v for k, v in params.items() if v is not None})


class RequireToken:
    """Refuse every request that does not carry our secret token."""

    def __init__(self, app, token: str):
        self.app = app
        self.expected = f"Bearer {token}".encode()

    async def __call__(self, scope, receive, send):
        if scope["type"] == "http":
            sent = dict(scope["headers"]).get(b"authorization", b"")
            # compare_digest takes the same time however wrong the guess is
            if not hmac.compare_digest(sent, self.expected):
                refuse = PlainTextResponse("missing or wrong token", 401, {"WWW-Authenticate": "Bearer"})
                return await refuse(scope, receive, send)
        await self.app(scope, receive, send)


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8000"))
    token = os.environ["MCP_TOKEN"]
    if not token:
        raise SystemExit("MCP_TOKEN is empty")
    app = mcp.streamable_http_app(
        # Only answer requests addressed to these names. This stops a web page you
        # visit from reaching the server through your browser (DNS rebinding).
        transport_security=TransportSecuritySettings(
            allowed_hosts=[f"localhost:{port}", f"127.0.0.1:{port}", f"mcp-server:{port}"],
        ),
    )
    uvicorn.run(
        RequireToken(app, token),
        host=os.environ.get("HOST", "127.0.0.1"),
        port=port,
        ssl_certfile=os.environ["TLS_CERT"],
        ssl_keyfile=os.environ["TLS_KEY"],
    )

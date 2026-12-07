"""Single-client MCP gateway. Only tailscaled can reach the two Unix listeners."""
import asyncio
import hashlib
import os
import re
import secrets
import sqlite3
import time
from contextlib import asynccontextmanager
from html import escape
from pathlib import Path

import httpx
import uvicorn
from mcp.server.auth.handlers.authorize import AuthorizationHandler
from mcp.server.auth.handlers.revoke import RevocationHandler
from mcp.server.auth.handlers.token import TokenHandler
from mcp.server.auth.middleware.client_auth import ClientAuthenticator
from mcp.server.auth.provider import (
    AccessToken, AuthorizationCode, AuthorizeError, RefreshToken, TokenError,
    construct_redirect_uri,
)
from mcp.server.auth.routes import build_metadata, create_protected_resource_routes
from mcp.server.auth.settings import ClientRegistrationOptions, RevocationOptions
from mcp.server.transport_security import RequestBodyLimitMiddleware
from mcp.shared.auth import OAuthClientInformationFull, OAuthToken
from pydantic import AnyHttpUrl
from starlette.applications import Starlette
from starlette.background import BackgroundTask
from starlette.middleware.base import BaseHTTPMiddleware
from starlette.responses import HTMLResponse, JSONResponse, PlainTextResponse, RedirectResponse, StreamingResponse
from starlette.routing import Route

PUBLIC = os.environ["PUBLIC_ORIGIN"]
PRIVATE = os.environ["APPROVAL_ORIGIN"]
OWNER = os.environ["APPROVER"]
DATA = Path(os.environ.get("STATE_DIRECTORY", "/state"))
RESOURCE = PUBLIC + "/mcp"
CLIENT = "penpot-gemini"
GOOGLE_CALLBACK = re.compile(r"https://oauth-redirect(?:-sandbox|-test)?\.googleusercontent\.com/[ra]/[A-Za-z0-9_-][A-Za-z0-9._-]{0,299}")
SCOPE = "penpot"
os.umask(0o077)
db = sqlite3.connect(DATA / "gateway.sqlite3")
db.row_factory = sqlite3.Row
db.executescript("""
    CREATE TABLE IF NOT EXISTS client (
        id INTEGER PRIMARY KEY CHECK (id = 1), secret TEXT NOT NULL,
        callback TEXT, penpot_key TEXT
    );
    CREATE TABLE IF NOT EXISTS tokens (
        digest BLOB PRIMARY KEY, kind TEXT NOT NULL, expires INTEGER NOT NULL,
        challenge TEXT, callback TEXT
    );
""")
with db:
    db.execute("INSERT OR IGNORE INTO client(id, secret) VALUES(1, ?)", (secrets.token_urlsafe(32),))


def config():
    return db.execute("SELECT * FROM client WHERE id = 1").fetchone()


def digest(value):
    return hashlib.sha256(value.encode()).digest()


def store_token(kind, lifetime, challenge=None, callback=None):
    token = secrets.token_urlsafe(32)
    db.execute("INSERT INTO tokens VALUES(?, ?, ?, ?, ?)",
               (digest(token), kind, int(time.time()) + lifetime, challenge, callback))
    return token


def lookup(kind, token):
    return db.execute("SELECT * FROM tokens WHERE digest = ? AND kind = ? AND expires > ?",
                      (digest(token), kind, time.time())).fetchone()


class Provider:
    # Only the private, same-origin approval POST supplies a candidate callback and key.
    def __init__(self, callback=None, penpot_key=None):
        self.callback = callback
        self.penpot_key = penpot_key

    async def get_client(self, client_id):
        if client_id != CLIENT:
            return None
        row = config()
        callback = row["callback"] or self.callback
        return OAuthClientInformationFull(client_id=CLIENT, client_secret=row["secret"],
                                          redirect_uris=[callback] if callback else [],
                                          token_endpoint_auth_method="client_secret_post", scope=SCOPE)

    async def authorize(self, client, params):
        if not self.penpot_key or str(params.redirect_uri) != self.callback:
            raise AuthorizeError("access_denied")
        if params.resource not in (None, RESOURCE):
            raise AuthorizeError("invalid_target")
        with db:
            if config()["callback"] not in (None, self.callback):
                raise AuthorizeError("access_denied")
            db.execute("UPDATE client SET callback = ?, penpot_key = ? WHERE id = 1",
                       (self.callback, self.penpot_key))
            db.execute("DELETE FROM tokens")
            code = store_token("code", 120, params.code_challenge, self.callback)
        return construct_redirect_uri(self.callback, code=code, state=params.state)

    async def load_authorization_code(self, client, code):
        row = lookup("code", code)
        if row:
            return AuthorizationCode(code=code, client_id=CLIENT, scopes=[SCOPE], resource=RESOURCE,
                                     expires_at=row["expires"], code_challenge=row["challenge"],
                                     redirect_uri=row["callback"], redirect_uri_provided_explicitly=True)

    async def exchange_authorization_code(self, client, authorization_code):
        with db:
            if not lookup("code", authorization_code.code):
                raise TokenError("invalid_grant")
            db.execute("DELETE FROM tokens WHERE kind = 'code'")
            return self.issue(store_token("refresh", 30 * 86400))

    @staticmethod
    def issue(refresh):
        access = store_token("access", 3600)
        return OAuthToken(access_token=access, refresh_token=refresh, token_type="Bearer",
                          expires_in=3600, scope=SCOPE)

    async def load_refresh_token(self, client, refresh_token):
        row = lookup("refresh", refresh_token)
        if row:
            return RefreshToken(token=refresh_token, client_id=CLIENT, scopes=[SCOPE],
                                resource=RESOURCE, expires_at=row["expires"])

    async def exchange_refresh_token(self, client, refresh_token, scopes):
        with db:
            if scopes != [SCOPE] or not lookup("refresh", refresh_token.token):
                raise TokenError("invalid_grant")
            db.execute("DELETE FROM tokens WHERE expires <= ?", (time.time(),))
            return self.issue(refresh_token.token)

    async def load_access_token(self, token):
        row = lookup("access", token)
        if row:
            return AccessToken(token=token, client_id=CLIENT, scopes=[SCOPE],
                               resource=RESOURCE, expires_at=row["expires"])

    async def revoke_token(self, token):
        with db:
            db.execute("DELETE FROM tokens")


def page(body):
    return HTMLResponse('<!doctype html><html lang="en"><meta charset="utf-8">'
                        '<meta name="viewport" content="width=device-width,initial-scale=1">'
                        '<title>Penpot and Gemini</title><main>' + body + '</main></html>')


async def setup(request):
    return page(f'<h1>Connect Gemini to Penpot</h1><p>In Gemini, add a custom connected app with these settings.</p>'
                f'<dl><dt>MCP server URL</dt><dd><code>{RESOURCE}</code></dd>'
                f'<dt>Client ID</dt><dd><code>{CLIENT}</code></dd>'
                f'<dt>Client secret</dt><dd><code>{config()["secret"]}</code></dd></dl>'
                '<p>Choose Next in Gemini. On the approval page, enter the MCP key from '
                'your Penpot account settings under Integrations.</p>'
                '<form method="post" action="/disconnect"><button>Revoke access and rotate client secret</button></form>')


async def disconnect(request):
    with db:
        db.execute("DELETE FROM tokens")
        db.execute("UPDATE client SET callback = NULL, penpot_key = NULL, secret = ? WHERE id = 1",
                   (secrets.token_urlsafe(32),))
    return RedirectResponse(PRIVATE + "/", status_code=303)


async def approval(request):
    fields = request.query_params if request.method == "GET" else await request.form()
    callback = fields.get("redirect_uri", "")
    if (fields.get("client_id") != CLIENT or not isinstance(callback, str) or not GOOGLE_CALLBACK.fullmatch(callback)
            or fields.get("code_challenge_method") != "S256"
            or not re.fullmatch(r"[A-Za-z0-9_-]{43}", str(fields.get("code_challenge", "")))
            or config()["callback"] not in (None, callback)):
        return PlainTextResponse("Unrecognized Gemini client or callback.", status_code=400)
    if request.method == "POST":
        key = fields.get("penpot_key", "").strip()
        if not re.fullmatch(r"[A-Za-z0-9._~+/=-]{8,4096}", key):
            return PlainTextResponse("Enter the MCP key from Penpot's Integrations page.", status_code=400)
        return await AuthorizationHandler(Provider(callback, key)).handle(request)

    hidden = "".join(f'<input type="hidden" name="{escape(k)}" value="{escape(v)}">'
                     for k, v in fields.items() if k in {"client_id", "redirect_uri", "response_type", "scope",
                                                         "resource", "state", "code_challenge", "code_challenge_method"})
    return page(f'<h1>Allow Gemini to use Penpot?</h1><p>Approve only the connection you just started '
                f'in your Gemini account. It can read and edit designs through your Penpot MCP session.</p>'
                f'<p>Google callback <code>{escape(callback)}</code></p>'
                f'<form method="post" action="/authorize">{hidden}<label>Penpot MCP key '
                '<input name="penpot_key" type="password" autocomplete="off" required></label> '
                '<button>Approve connection</button></form>')


async def redirect_to_approval(request):
    return RedirectResponse(PRIVATE + "/authorize?" + request.url.query, status_code=302,
                            headers={"Cache-Control": "no-store", "Referrer-Policy": "no-referrer"})


async def proxy(request):
    auth = request.headers.get("authorization", "").split()
    if len(auth) != 2 or auth[0].lower() != "bearer" or not lookup("access", auth[1]):
        return JSONResponse({"error": "invalid_token"}, status_code=401, headers={
            "WWW-Authenticate": f'Bearer resource_metadata="{PUBLIC}/.well-known/oauth-protected-resource/mcp"',
            "Cache-Control": "no-store"})
    if request.url.query:
        return PlainTextResponse("Unexpected query parameters.", status_code=400)
    allowed_headers = ("accept", "content-type", "mcp-session-id", "mcp-protocol-version", "last-event-id")
    headers = {name: request.headers[name] for name in allowed_headers if name in request.headers}
    http = request.app.state.http
    upstream = http.build_request(request.method, "http://penpot-mcp:4401/mcp", headers=headers,
                                  params={"userToken": config()["penpot_key"]}, content=await request.body())
    try:
        reply = await http.send(upstream, stream=True)
    except httpx.RequestError:
        return PlainTextResponse("Penpot MCP is unavailable.", status_code=502)
    headers = {name: reply.headers[name] for name in ("content-type", "mcp-session-id", "mcp-protocol-version")
               if name in reply.headers}
    headers["Cache-Control"] = "no-store"
    return StreamingResponse(reply.aiter_bytes(), status_code=reply.status_code,
                             headers=headers, background=BackgroundTask(reply.aclose))


@asynccontextmanager
async def lifespan(app):
    async with httpx.AsyncClient(trust_env=False, timeout=httpx.Timeout(120, connect=5)) as http:
        app.state.http = http
        yield


registration = ClientRegistrationOptions(enabled=False, valid_scopes=[SCOPE])
revocation = RevocationOptions(enabled=True)
metadata = build_metadata(AnyHttpUrl(PUBLIC), None, registration, revocation)
metadata.token_endpoint_auth_methods_supported = ["client_secret_post"]
metadata.revocation_endpoint_auth_methods_supported = ["client_secret_post"]


async def discovery(request):
    return JSONResponse(metadata.model_dump(mode="json", exclude_none=True))


async def token_request(request):
    form = await request.form()
    if form.get("resource") not in (None, RESOURCE):
        return JSONResponse({"error": "invalid_target"}, status_code=400)
    return await token_handler.handle(request)


provider = Provider()
authenticator = ClientAuthenticator(provider)
token_handler = TokenHandler(provider, authenticator)
public = Starlette(routes=[
    Route("/.well-known/oauth-authorization-server", discovery),
    Route("/token", token_request, methods=["POST"]),
    Route("/authorize", redirect_to_approval),
    Route("/mcp", proxy, methods=["GET", "POST", "DELETE"]),
    Route("/revoke", RevocationHandler(provider, authenticator).handle, methods=["POST"]),
    *create_protected_resource_routes(AnyHttpUrl(RESOURCE), [AnyHttpUrl(PUBLIC)], [SCOPE]),
], lifespan=lifespan)
private = Starlette(routes=[Route("/", setup), Route("/authorize", approval, methods=["GET", "POST"]),
                            Route("/disconnect", disconnect, methods=["POST"])])


async def owner_only(request, call_next):
    if (request.headers.getlist("tailscale-user-login") != [OWNER]
            or (request.method == "POST" and request.headers.getlist("origin") != [PRIVATE])):
        return PlainTextResponse("Only the configured Tailscale account can approve this connection.", status_code=403)
    response = await call_next(request)
    response.headers.update({"Cache-Control": "no-store", "Referrer-Policy": "same-origin",
                             "X-Frame-Options": "DENY", "X-Content-Type-Options": "nosniff",
                             "Content-Security-Policy": "default-src 'none'; base-uri 'none'; frame-ancestors 'none'"})
    return response


private.add_middleware(BaseHTTPMiddleware, dispatch=owner_only)


async def main():
    servers = []
    for app, name, limit in [(public, "public", 8 * 1024 * 1024), (private, "approval", 32 * 1024)]:
        path = DATA / f"{name}.sock"
        path.unlink(missing_ok=True)
        app = RequestBodyLimitMiddleware(app, limit)
        servers.append(uvicorn.Server(uvicorn.Config(app, uds=str(path), proxy_headers=False,
                                                     access_log=False, limit_concurrency=64)))
    tasks = [asyncio.create_task(server.serve()) for server in servers]
    try:
        await asyncio.wait(tasks, return_when=asyncio.FIRST_COMPLETED)
    finally:
        for server in servers:
            server.should_exit = True
        await asyncio.gather(*tasks)


if __name__ == "__main__":
    asyncio.run(main())

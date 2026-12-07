"""Run with the image's Python environment: python -m unittest test_gateway."""
import base64
import hashlib
import os
import sqlite3
import tempfile
import unittest
from functools import partial
from urllib.parse import parse_qs, urlsplit
from unittest.mock import patch

import httpx
from starlette.testclient import TestClient


class GatewayTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        state = tempfile.TemporaryDirectory()
        cls.addClassCleanup(state.cleanup)
        with patch.dict(os.environ, PUBLIC_ORIGIN="https://public.example", APPROVAL_ORIGIN="https://private.example",
                        APPROVER="owner@example.com", STATE_DIRECTORY=state.name):
            # TestClient serves each application on its own thread. Production uses one event loop.
            with patch("sqlite3.connect", partial(sqlite3.connect, check_same_thread=False)):
                import gateway
        cls.gateway = gateway
        cls.addClassCleanup(gateway.db.close)

    def test_link_use_refresh_and_revoke(self):
        g = self.gateway
        owner = {"Tailscale-User-Login": g.OWNER, "Origin": g.PRIVATE}
        callback = "https://oauth-redirect.googleusercontent.com/r/user_bound_custom-mcp-test"
        verifier = "a" * 64
        challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).decode().rstrip("=")
        form = dict(client_id=g.CLIENT, redirect_uri=callback, state="test-state", resource=g.RESOURCE,
                    response_type="code", scope=g.SCOPE, code_challenge=challenge, code_challenge_method="S256")
        key = "disposable-test-design-key"

        with TestClient(g.public) as public, TestClient(g.private) as private:
            self.assertEqual(public.get("/", headers=owner).status_code, 404)
            self.assertEqual(public.post("/register").status_code, 404)
            self.assertEqual(public.post("/mcp", headers=owner).status_code, 401)
            self.assertEqual(private.get("/").status_code, 403)
            self.assertEqual(private.get("/", headers={"Tailscale-User-Login": "other@example.com"}).status_code, 403)
            self.assertIn(g.config()["secret"], private.get("/", headers=owner).text)
            self.assertEqual(private.post("/authorize", data=form, headers={**owner, "Origin": "https://elsewhere.example"}).status_code, 403)
            self.assertEqual(private.get("/authorize", params={**form, "redirect_uri": "https://example.com/r/test"}, headers=owner).status_code, 400)
            start = public.get("/authorize", params=form, follow_redirects=False)
            self.assertTrue(start.headers["location"].startswith(g.PRIVATE + "/authorize?"))
            self.assertEqual(private.get("/authorize", params=form, headers=owner).status_code, 200)
            approval = private.post("/authorize", data={**form, "penpot_key": key}, headers=owner, follow_redirects=False)
            self.assertEqual(approval.status_code, 302)
            result = parse_qs(urlsplit(approval.headers["location"]).query)
            self.assertEqual(result["state"], ["test-state"])
            self.assertEqual(private.get("/authorize", params={**form, "redirect_uri": callback + "-other"}, headers=owner).status_code, 400)
            exchange = dict(grant_type="authorization_code", code=result["code"][0], code_verifier=verifier,
                            client_id=g.CLIENT, client_secret=g.config()["secret"], redirect_uri=callback, resource=g.RESOURCE)
            self.assertEqual(public.post("/token", data={**exchange, "resource": "https://other.example/mcp"}).status_code, 400)
            self.assertEqual(public.post("/token", data={**exchange, "client_secret": "incorrect"}).status_code, 401)
            self.assertEqual(public.post("/token", data={**exchange, "code_verifier": "incorrect"}).status_code, 400)
            token = public.post("/token", data=exchange).json()
            self.assertEqual(public.post("/token", data=exchange).status_code, 400)

            def upstream(request):
                self.assertEqual(request.url.host, "penpot-mcp")
                self.assertEqual(request.url.params["userToken"], key)
                self.assertNotIn("authorization", request.headers)
                self.assertNotIn("cookie", request.headers)
                self.assertEqual(request.headers["mcp-session-id"], "example-session")
                return httpx.Response(200, json={"ok": True})

            with patch.object(g.public.state, "http", httpx.AsyncClient(transport=httpx.MockTransport(upstream))):
                headers = {"Authorization": "Bearer " + token["access_token"], "Mcp-Session-Id": "example-session",
                           "Cookie": "session=private"}
                self.assertEqual(public.post("/mcp", headers=headers, json={}).json(), {"ok": True})
                self.assertEqual(public.post("/mcp?userToken=replacement", headers=headers).status_code, 400)
            refresh = dict(client_id=g.CLIENT, client_secret=g.config()["secret"], grant_type="refresh_token",
                           refresh_token=token["refresh_token"])
            self.assertEqual(public.post("/token", data=refresh).status_code, 200)
            revoked = public.post("/revoke", data=dict(client_id=g.CLIENT, client_secret=g.config()["secret"],
                                                       token=token["refresh_token"]))
            self.assertEqual(revoked.status_code, 200)
            self.assertEqual(public.post("/mcp", headers=headers).status_code, 401)
            self.assertEqual(public.post("/token", data=refresh).status_code, 400)

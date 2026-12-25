#!/usr/bin/env python3
"""Exercise app_releases public-read/admin-write behavior through PostgREST."""
import base64
import hashlib
import hmac
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request

BASE = os.environ["POSTGREST_URL"].rstrip("/")
SECRET = os.environ["TEST_JWT_SECRET"].encode()
ADMIN = "00000000-0000-4000-8000-000000000001"
MEMBER = "00000000-0000-4000-8000-000000000002"


def b64(data: bytes) -> str:
    return base64.urlsafe_b64encode(data).rstrip(b"=").decode()


def token(sub: str | None = None, role: str = "anon") -> str:
    now = int(time.time())
    claims = {
        "iss": "supabase",
        "aud": "authenticated" if role == "authenticated" else "anon",
        "role": role,
        "iat": now - 5,
        "exp": now + 300,
    }
    if sub:
        claims["sub"] = sub
    head = b64(json.dumps({"alg": "HS256", "typ": "JWT"}, separators=(",", ":")).encode())
    body = b64(json.dumps(claims, separators=(",", ":")).encode())
    signing = f"{head}.{body}".encode()
    signature = hmac.new(SECRET, signing, hashlib.sha256).digest()
    return f"{head}.{body}.{b64(signature)}"


def request(path: str, jwt: str | None = None, method: str = "GET", payload=None):
    headers = {"Accept": "application/json", "Prefer": "return=representation"}
    if jwt:
        headers["Authorization"] = f"Bearer {jwt}"
    data = None
    if payload is not None:
        data = json.dumps(payload).encode()
        headers["Content-Type"] = "application/json"
    req = urllib.request.Request(BASE + path, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=15) as response:
            raw = response.read().decode()
            try:
                body = json.loads(raw) if raw else None
            except json.JSONDecodeError:
                body = raw
            return response.status, body
    except urllib.error.HTTPError as error:
        raw = error.read().decode()
        try:
            body = json.loads(raw)
        except json.JSONDecodeError:
            body = raw
        return error.code, body


def assert_true(condition, message):
    if not condition:
        raise AssertionError(message)
    print(f"PASS: {message}")


def main():
    anon = token()
    member = token(MEMBER, "authenticated")
    admin = token(ADMIN, "authenticated")

    query = urllib.parse.urlencode({
        "select": "version_code,version_name,published",
        "order": "version_code.desc",
    })
    status, rows = request(f"/app_releases?{query}", anon)
    assert_true(status == 200 and isinstance(rows, list) and len(rows) == 1,
                "anonymous PostgREST read returns only the published release")
    assert_true(rows[0]["published"] is True,
                "anonymous response contains no unpublished draft")

    status, rows = request(f"/app_releases?{query}", member)
    assert_true(status == 200 and isinstance(rows, list) and len(rows) == 1,
                "authenticated non-admin sees only published releases")

    status, rows = request(f"/app_releases?{query}", admin)
    assert_true(status == 200 and isinstance(rows, list) and len(rows) == 2,
                "admin can read published and draft releases")

    payload = {
        "version_code": 104,
        "version_name": "PostgREST admin insert",
        "release_notes": "CI integration test",
        "apk_url": "https://example.invalid/app-104.apk",
        "published": False,
        "created_by": ADMIN,
    }
    status, _ = request("/app_releases", anon, "POST", payload)
    assert_true(status in (401, 403),
                "anonymous PostgREST insert is denied")

    status, _ = request("/app_releases", member, "POST", payload)
    assert_true(status in (401, 403),
                "non-admin PostgREST insert is denied by RLS")

    status, inserted = request("/app_releases", admin, "POST", payload)
    assert_true(status == 201 and isinstance(inserted, list) and len(inserted) == 1,
                f"admin PostgREST insert succeeds (status={status})")

    release_id = inserted[0]["id"]
    patch_query = urllib.parse.urlencode({"id": f"eq.{release_id}"})
    status, updated = request(
        f"/app_releases?{patch_query}", admin, "PATCH",
        {"version_name": "PostgREST admin updated"},
    )
    assert_true(status == 200 and isinstance(updated, list)
                and updated[0]["version_name"] == "PostgREST admin updated",
                "admin PostgREST update succeeds")

    status, deleted = request(
        f"/app_releases?{patch_query}", admin, "DELETE"
    )
    assert_true(status == 200 and isinstance(deleted, list) and len(deleted) == 1,
                "admin PostgREST delete succeeds")

    print("PASS: app_releases PostgREST ACL/RLS integration suite")


if __name__ == "__main__":
    main()

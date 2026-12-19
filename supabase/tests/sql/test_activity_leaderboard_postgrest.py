#!/usr/bin/env python3
"""Exercise the activity leaderboard through an isolated PostgREST API."""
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
MEMBER_A = "00000000-0000-0000-0000-000000000001"
MEMBER_B = "00000000-0000-0000-0000-000000000002"
ADMIN = "00000000-0000-0000-0000-000000000099"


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


def get(path: str, jwt: str | None = None):
    headers = {"Accept": "application/json"}
    if jwt:
        headers["Authorization"] = f"Bearer {jwt}"
    request = urllib.request.Request(BASE + path, headers=headers)
    try:
        with urllib.request.urlopen(request, timeout=15) as response:
            raw = response.read().decode()
            return response.status, json.loads(raw) if raw else None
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
    member_a = token(MEMBER_A, "authenticated")
    member_b = token(MEMBER_B, "authenticated")
    admin = token(ADMIN, "authenticated")

    query = urllib.parse.urlencode({
        "select": "nickname,attended_count,activity_points",
        "order": "activity_points.desc",
    })
    status, rows = get(f"/activity_public_leaderboard?{query}", anon)
    assert_true(status == 200 and isinstance(rows, list) and len(rows) == 2,
                "anonymous client can read public leaderboard through PostgREST")
    assert_true(all(set(row) == {"nickname", "attended_count", "activity_points"} for row in rows),
                "REST response contains exactly the three approved public columns")
    assert_true(any(row["nickname"] == "會員" for row in rows),
                "blank public nickname uses the safe fallback label")
    assert_true(all(not row["nickname"].lower().startswith(MEMBER_A[:8]) for row in rows),
                "public response does not expose account UUIDs as nicknames")

    member_query = urllib.parse.urlencode({
        "select": "user_id,nickname,attended_count,late_count,no_show_count,checkin_points,completion_points,activity_points"
    })
    status, _ = get(f"/activity_member_stats?{member_query}", anon)
    assert_true(status in (401, 403),
                "anonymous client cannot read the private member statistics view")

    status, rows = get(f"/activity_member_stats?{member_query}", member_a)
    assert_true(status == 200 and isinstance(rows, list) and len(rows) == 1,
                f"authenticated member can read their own member statistics (status={status}, body={rows!r})")
    assert_true(rows[0].get("user_id") == MEMBER_A,
                "member statistics are restricted to the caller's own account")
    assert_true(rows[0].get("activity_points") == 20,
                "member statistics preserve the expected aggregate values")

    status, rows = get(f"/activity_member_stats?{member_query}", member_b)
    assert_true(status == 200 and isinstance(rows, list) and len(rows) == 1,
                "a second authenticated member can read their own statistics")
    assert_true(rows[0].get("user_id") == MEMBER_B,
                "a second member cannot see the first member's row")

    status, rows = get(f"/activity_member_stats?{member_query}", admin)
    assert_true(status == 200 and isinstance(rows, list) and len(rows) == 2,
                "authenticated admin can read both member statistics rows")

    status, _ = get("/rpc/activity_public_leaderboard_rows", anon)
    assert_true(status == 404,
                "private projection function is not exposed as a PostgREST RPC")

    print("PASS: activity leaderboard PostgREST integration suite")


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
import json
import os
import re
import urllib.request
import http.cookiejar

panel_port = os.environ["PANEL_PORT"]
panel_user = os.environ["PANEL_USER"]
panel_password = os.environ["PANEL_PASSWORD"]
vless_uuid = os.environ["VLESS_UUID"]
vless_sub_id = os.environ["VLESS_SUB_ID"]
vless_port = int(os.environ["VLESS_PORT"])
tailscale_ip = os.environ.get("TAILSCALE_IP", "")
remark = "tailscale-vless"
base = f"http://127.0.0.1:{panel_port}"

cookie_jar = http.cookiejar.CookieJar()
opener = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(cookie_jar))


def request(path, data=None, headers=None):
    request_headers = {
        "User-Agent": "Mozilla/5.0",
        "Accept": "application/json, text/plain, */*",
    }
    if headers:
        request_headers.update(headers)
    body = None
    if data is not None:
        body = json.dumps(data).encode("utf-8")
        request_headers["Content-Type"] = "application/json"
    req = urllib.request.Request(
        base + path,
        data=body,
        headers=request_headers,
        method="POST" if data is not None else "GET",
    )
    with opener.open(req, timeout=30) as resp:
        return resp.status, resp.read().decode("utf-8")


def csrf_from_html(html):
    match = re.search(r'name="csrf-token" content="([^"]+)"', html)
    return match.group(1) if match else ""


_, html = request("/")
csrf = csrf_from_html(html)
_, text = request(
    "/login",
    {
        "username": panel_user,
        "password": panel_password,
        "twoFactorCode": "",
    },
    {"X-CSRF-Token": csrf, "X-Requested-With": "XMLHttpRequest"},
)
login = json.loads(text)
if not login.get("success"):
    raise SystemExit(f"3x-ui login failed: {login.get('msg')}")

_, panel_html = request("/panel/")
csrf = csrf_from_html(panel_html) or csrf
api_headers = {
    "X-CSRF-Token": csrf,
    "X-Requested-With": "XMLHttpRequest",
    "Origin": base,
    "Referer": base + "/panel/",
}

_, text = request("/panel/api/inbounds/list", headers=api_headers)
inbounds = json.loads(text).get("obj") or []
if any(item.get("port") == vless_port or item.get("remark") == remark for item in inbounds):
    print(f"VLESS inbound {remark} on port {vless_port} already exists.")
else:
    settings = {
        "clients": [
            {
                "id": vless_uuid,
                "flow": "",
                "email": "nvdadmin",
                "limitIp": 0,
                "totalGB": 0,
                "expiryTime": 0,
                "enable": True,
                "tgId": "",
                "subId": vless_sub_id,
                "reset": 0,
            }
        ],
        "decryption": "none",
        "fallbacks": [],
    }
    stream_settings = {
        "network": "tcp",
        "security": "none",
        "tcpSettings": {
            "acceptProxyProtocol": False,
            "header": {"type": "none"},
        },
    }
    sniffing = {
        "enabled": True,
        "destOverride": ["http", "tls", "quic"],
        "metadataOnly": False,
        "routeOnly": False,
    }
    allocate = {"strategy": "always", "refresh": 0, "concurrency": 0}
    payload = {
        "up": 0,
        "down": 0,
        "total": 0,
        "remark": remark,
        "enable": True,
        "expiryTime": 0,
        "listen": "",
        "port": vless_port,
        "protocol": "vless",
        "settings": json.dumps(settings, separators=(",", ":")),
        "streamSettings": json.dumps(stream_settings, separators=(",", ":")),
        "sniffing": json.dumps(sniffing, separators=(",", ":")),
        "allocate": json.dumps(allocate, separators=(",", ":")),
    }
    _, text = request("/panel/api/inbounds/add", payload, api_headers)
    result = json.loads(text)
    if not result.get("success"):
        raise SystemExit(f"Failed to create VLESS inbound: {result.get('msg')}")
    print(f"Created VLESS inbound {remark} on port {vless_port}.")

if tailscale_ip:
    link = (
        f"vless://{vless_uuid}@{tailscale_ip}:{vless_port}"
        f"?encryption=none&security=none&type=tcp#{remark}"
    )
    print("VLESS_LINK=" + link)

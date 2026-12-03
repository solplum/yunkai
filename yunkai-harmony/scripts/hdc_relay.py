#!/usr/bin/env python3
"""Authenticated Companion HDC Relay for Yunkai HarmonyOS (Phase H3/H4).

Bridges HTTP /v1/action calls from the HarmonyOS device/emulator (e.g. via
`hdc rport tcp:18765 tcp:18765`) into real `hdc -t <target> shell` actions.
Uses only Python 3 standard library. Never uses `aa start -d` or CLI
`uitest uiInput text` for multi-screen or Chinese input.
"""
from __future__ import annotations

import argparse
import base64
import hmac
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any


REMOTE_TMP_PREFIX = "/data/local/tmp/yunkai_relay_"
BOUNDS_RE = re.compile(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]")


def resolve_hdc(explicit: str = "") -> str:
    if explicit and Path(explicit).exists():
        return explicit
    sdk = os.environ.get("DEVECO_SDK_HOME") or r"D:\Huawei\DevEcoStudio\sdk"
    candidate = Path(sdk) / "default" / "openharmony" / "toolchains" / ("hdc.exe" if os.name == "nt" else "hdc")
    if candidate.exists():
        return str(candidate)
    found = shutil.which("hdc") or shutil.which("hdc.exe")
    if found:
        return found
    raise FileNotFoundError("Unable to locate hdc binary")


def run_hdc(hdc: str, target: str, args: list[str], timeout: float = 20.0) -> subprocess.CompletedProcess[str]:
    cmd = [hdc]
    if target:
        cmd.extend(["-t", target])
    cmd.extend(args)
    return subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=timeout)


def detect_displays(hdc: str, target: str) -> dict[str, Any]:
    param_res = run_hdc(hdc, target, ["shell", "param", "get", "const.window.multi_screen_enable"], timeout=8.0)
    multi_val = (param_res.stdout or "").strip().lower()
    wm_multi = param_res.returncode == 0 and multi_val in ("1", "true", "yes", "on")

    disp_res = run_hdc(hdc, target, ["shell", "hidumper", "-s", "DisplayManagerService", "-a", "-a"], timeout=8.0)
    disp_out = disp_res.stdout or ""
    display_ids: list[int] = []
    if disp_res.returncode == 0 and disp_out.strip() != "":
        for m in re.finditer(
            r"(?:^\s*DisplayId\s*[:=]\s*(\d+)\s*$|^-+\s*Display ID:\s*(\d+)\s*-+$)",
            disp_out,
            re.IGNORECASE | re.MULTILINE,
        ):
            raw_id = m.group(1) if m.group(1) is not None else m.group(2)
            if raw_id is not None:
                val = int(raw_id)
                if val not in display_ids:
                    display_ids.append(val)

    return {
        "probeOk": disp_res.returncode == 0 and len(display_ids) > 0,
        "wmMultiScreenEnable": wm_multi,
        "canCreateVirtualScreen": wm_multi,
        "rawParam": multi_val,
        "displayIds": display_ids,
    }


def detect_foreground_bundle(hdc: str, target: str) -> str:
    res = run_hdc(hdc, target, ["shell", "aa", "dump", "-a"], timeout=10.0)
    if res.returncode != 0:
        return ""
    out = res.stdout or ""
    m = re.search(r"bundle name \[([^\]]+)\][\s\S]{0,200}?state #FOREGROUND", out)
    return m.group(1) if m else ""


def handle_action(hdc: str, target: str, payload: dict[str, Any]) -> tuple[int, dict[str, Any]]:
    if not isinstance(payload, dict):
        return 400, {"ok": False, "displayId": 0, "detail": "invalid_payload_object"}
    action = str(payload.get("action", "")).strip()
    raw_disp = payload.get("displayId", 0)
    if isinstance(raw_disp, bool) or not isinstance(raw_disp, int) or raw_disp < 0:
        return 400, {"ok": False, "displayId": 0, "detail": "invalid_displayId"}
    display_id = raw_disp

    if not action:
        return 400, {"ok": False, "displayId": display_id, "detail": "missing_action"}

    if action == "probe":
        res = run_hdc(hdc, "", ["list", "targets"], timeout=8.0)
        lines = [
            ln.strip()
            for ln in (res.stdout or "").splitlines()
            if ln.strip() and ln.strip() != "[Empty]" and not ln.strip().startswith("[")
        ]
        online = res.returncode == 0 and ((target in lines) if target else len(lines) > 0)
        return 200, {
            "ok": online,
            "displayId": 0,
            "detail": f"target={target or 'auto'} online={online}",
        }

    if action == "probeCapabilities":
        caps = detect_displays(hdc, target)
        return 200, {
            "ok": bool(caps.get("probeOk", False)),
            "displayId": display_id,
            "capabilitiesJson": json.dumps(caps, ensure_ascii=False),
            "detail": "ok" if caps.get("probeOk", False) else "display_probe_failed",
        }

    # Check non-zero display availability honestly instead of silently routing to display 0.
    if display_id != 0:
        caps = detect_displays(hdc, target)
        if display_id not in caps["displayIds"]:
            return 200, {
                "ok": False,
                "displayId": display_id,
                "detail": f"display_{display_id}_unavailable_wm_multi={caps['wmMultiScreenEnable']}",
            }
        if action in ("dumpLayout", "clickAt", "swipeBetween", "pressBack", "triggerKey"):
            return 200, {
                "ok": False,
                "displayId": display_id,
                "detail": "multi_display_input_requires_ohos_uitest_driver",
            }

    if action == "dumpLayout":
        remote = f"{REMOTE_TMP_PREFIX}{uuid.uuid4().hex}.json"
        with tempfile.TemporaryDirectory() as td:
            local = str(Path(td) / "layout.json")
            cmd = ["shell", "uitest", "dumpLayout", "-p", remote]
            try:
                bundle_before = detect_foreground_bundle(hdc, target)
                res = run_hdc(hdc, target, cmd, timeout=20.0)
                if res.returncode != 0:
                    return 200, {"ok": False, "displayId": display_id, "detail": f"dumpLayout_failed:{res.stderr or res.stdout}"}
                bundle_after = detect_foreground_bundle(hdc, target)
                if bundle_before == "" or bundle_after == "" or bundle_before != bundle_after:
                    return 200, {
                        "ok": False,
                        "displayId": display_id,
                        "detail": f"foreground_bundle_uncertain_or_changed:{bundle_before}->{bundle_after}",
                    }
                recv = run_hdc(hdc, target, ["file", "recv", remote, local], timeout=20.0)
                if recv.returncode != 0 or not Path(local).exists():
                    return 200, {"ok": False, "displayId": display_id, "detail": f"recv_layout_failed:{recv.stderr or recv.stdout}"}
                layout_text = Path(local).read_text(encoding="utf-8", errors="replace")
                return 200, {
                    "ok": True,
                    "displayId": display_id,
                    "bundleName": bundle_after,
                    "layoutJson": layout_text,
                    "detail": "ok",
                }
            finally:
                run_hdc(hdc, target, ["shell", "rm", "-f", remote], timeout=5.0)

    if action == "screenCap":
        remote = f"{REMOTE_TMP_PREFIX}{uuid.uuid4().hex}.jpeg"
        with tempfile.TemporaryDirectory() as td:
            local = str(Path(td) / "screen.jpeg")
            cmd = ["shell", "snapshot_display", "-i", str(display_id), "-f", remote] if display_id > 0 else ["shell", "snapshot_display", "-f", remote]
            try:
                res = run_hdc(hdc, target, cmd, timeout=20.0)
                if res.returncode != 0:
                    return 200, {"ok": False, "displayId": display_id, "detail": f"screencap_failed:{res.stderr or res.stdout}"}
                recv = run_hdc(hdc, target, ["file", "recv", remote, local], timeout=20.0)
                if recv.returncode != 0 or not Path(local).exists():
                    return 200, {"ok": False, "displayId": display_id, "detail": f"recv_screencap_failed:{recv.stderr or recv.stdout}"}
                b64 = base64.b64encode(Path(local).read_bytes()).decode("ascii")
                return 200, {
                    "ok": True,
                    "displayId": display_id,
                    "imageBase64": b64,
                    "detail": "ok",
                }
            finally:
                run_hdc(hdc, target, ["shell", "rm", "-f", remote], timeout=5.0)

    if action == "clickAt":
        x = int(payload.get("x", -1))
        y = int(payload.get("y", -1))
        if x < 0 or y < 0:
            return 400, {"ok": False, "displayId": display_id, "detail": "invalid_coordinates"}
        res = run_hdc(hdc, target, ["shell", "uitest", "uiInput", "click", str(x), str(y)], timeout=12.0)
        return 200, {
            "ok": res.returncode == 0,
            "displayId": display_id,
            "detail": (res.stdout or res.stderr or "ok").strip(),
        }

    if action == "swipeBetween":
        x1 = int(payload.get("x", 0))
        y1 = int(payload.get("y", 0))
        x2 = int(payload.get("x2", 0))
        y2 = int(payload.get("y2", 0))
        speed = int(payload.get("speed", 600) or 600)
        res = run_hdc(hdc, target, ["shell", "uitest", "uiInput", "swipe", str(x1), str(y1), str(x2), str(y2), str(speed)], timeout=12.0)
        return 200, {
            "ok": res.returncode == 0,
            "displayId": display_id,
            "detail": (res.stdout or res.stderr or "ok").strip(),
        }

    if action == "pressBack":
        res = run_hdc(hdc, target, ["shell", "uitest", "uiInput", "keyEvent", "Back"], timeout=10.0)
        return 200, {
            "ok": res.returncode == 0,
            "displayId": display_id,
            "detail": (res.stdout or res.stderr or "ok").strip(),
        }

    if action == "triggerKey":
        key_code = int(payload.get("keyCode", 0) or 0)
        if key_code <= 0:
            return 400, {"ok": False, "displayId": display_id, "detail": "invalid_keyCode"}
        res = run_hdc(hdc, target, ["shell", "uitest", "uiInput", "keyEvent", str(key_code)], timeout=10.0)
        return 200, {
            "ok": res.returncode == 0,
            "displayId": display_id,
            "detail": (res.stdout or res.stderr or "ok").strip(),
        }

    if action == "virtualDisplay":
        caps = detect_displays(hdc, target)
        if not caps["wmMultiScreenEnable"]:
            return 200, {
                "ok": False,
                "displayId": display_id,
                "capabilitiesJson": json.dumps(caps, ensure_ascii=False),
                "detail": "WM_MULTI_SCREEN_ENABLE_disabled_on_target",
            }
        return 200, {
            "ok": False,
            "displayId": display_id,
            "capabilitiesJson": json.dumps(caps, ensure_ascii=False),
            "detail": "virtual_screen_creation_requires_token_shell_driver",
        }

    if action == "releaseVirtualDisplay":
        return 200, {
            "ok": True,
            "displayId": display_id,
            "detail": "no_virtual_display_driver_bound",
        }

    return 400, {"ok": False, "displayId": display_id, "detail": f"unsupported_action:{action}"}


class RelayHandler(BaseHTTPRequestHandler):
    hdc_path: str = ""
    target_serial: str = ""
    bearer_token: str = ""
    timeout: float = 20.0

    def log_message(self, fmt: str, *args: Any) -> None:
        return

    def _send_json(self, code: int, obj: dict[str, Any]) -> None:
        body = json.dumps(obj, ensure_ascii=False).encode("utf-8")
        self.send_response(code)
        self.send_header("Content-Type", "application/json; charset=utf-8")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self) -> None:
        if self.path.rstrip("/") != "/v1/action":
            self._send_json(404, {"ok": False, "displayId": 0, "detail": "not_found"})
            return

        if self.bearer_token:
            auth = self.headers.get("Authorization", "")
            expected = f"Bearer {self.bearer_token}"
            if not hmac.compare_digest(auth.encode("utf-8"), expected.encode("utf-8")):
                self._send_json(401, {"ok": False, "displayId": 0, "detail": "unauthorized"})
                return

        ctype = self.headers.get("Content-Type", "").lower()
        if "application/json" not in ctype:
            self._send_json(415, {"ok": False, "displayId": 0, "detail": "unsupported_content_type"})
            return

        try:
            length = int(self.headers.get("Content-Length", "0"))
        except ValueError:
            self._send_json(400, {"ok": False, "displayId": 0, "detail": "invalid_content_length"})
            return
        if length <= 0 or length > 2 * 1024 * 1024:
            self._send_json(400, {"ok": False, "displayId": 0, "detail": "invalid_content_length"})
            return

        try:
            raw = self.rfile.read(length)
        except (OSError, TimeoutError):
            self._send_json(408, {"ok": False, "displayId": 0, "detail": "request_body_timeout"})
            return
        if len(raw) != length:
            self._send_json(400, {"ok": False, "displayId": 0, "detail": "incomplete_request_body"})
            return
        try:
            payload = json.loads(raw.decode("utf-8"))
        except Exception:
            self._send_json(400, {"ok": False, "displayId": 0, "detail": "invalid_json"})
            return

        try:
            code, resp = handle_action(self.hdc_path, self.target_serial, payload)
        except Exception as exc:
            self._send_json(500, {"ok": False, "displayId": 0, "detail": str(exc)})
            return
        self._send_json(code, resp)


def main() -> int:
    ap = argparse.ArgumentParser(description="Yunkai Companion HDC HTTP Relay")
    ap.add_argument("--host", default="127.0.0.1")
    ap.add_argument("--port", type=int, default=18765)
    ap.add_argument("--target", default="127.0.0.1:5555")
    ap.add_argument("--token", default="")
    ap.add_argument("--allow-no-auth", action="store_true")
    ap.add_argument("--hdc", default="")
    args = ap.parse_args()

    is_loopback = args.host in ("127.0.0.1", "localhost", "::1")
    if not args.token:
        if not is_loopback or not args.allow_no_auth:
            ap.error("--token is required (or pass --allow-no-auth on loopback 127.0.0.1/localhost only)")

    RelayHandler.hdc_path = resolve_hdc(args.hdc)
    RelayHandler.target_serial = args.target
    RelayHandler.bearer_token = args.token

    srv = ThreadingHTTPServer((args.host, args.port), RelayHandler)
    print(f"yunkai hdc_relay listening on http://{args.host}:{args.port} target={args.target}", flush=True)
    try:
        srv.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        srv.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

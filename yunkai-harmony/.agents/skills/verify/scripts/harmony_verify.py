#!/usr/bin/env python3
"""Cross-platform verification driver for yunkai-harmony (HarmonyOS NEXT).

Uses only Python 3 standard library. Replaces legacy hardcoded-IP/coordinate
shell scripts with dynamic target discovery, unique remote temp paths, and
layout-bounds-based UI element resolution.
"""
from __future__ import annotations

import argparse
import datetime as dt
import json
import os
import re
import shlex
import shutil
import subprocess
import sys
import tempfile
import time
import uuid
from dataclasses import dataclass
from pathlib import Path
from typing import Any

BUNDLE = "com.zhuolin.yunkai"
ABILITY = "EntryAbility"
TEST_MODULE = "entry_test"
DEFAULT_HAP = "entry/build/default/outputs/default/entry-default-signed.hap"
TEST_HAP = "entry/build/default/outputs/ohosTest/entry-ohosTest-signed.hap"
REMOTE_TMP_PREFIX = "/data/local/tmp/yunkai_verify_"

SUITE_ALIASES = {
    "logictest": "logicTest",
    "thememodetest": "themeModeTest",
    "phaseh1test": "phaseH1Test",
    "phaseh2test": "phaseH2Test",
    "phaseh3test": "phaseH3Test",
    "phaseh4test": "phaseH4Test",
    "themesystemtest": "themeSystemTest",
    "actsabilitytest": "ActsAbilityTest",
    "abilitytest": "ActsAbilityTest",
    "all": "all",
}

READY_UI_MARKERS = (
    "想聊点什么？",
    "问我任何问题…",
    "新对话",
    "会话",
    "设置",
    "技能库",
    "核心记忆",
)

KEY_CODE_MAP = {
    "back": "Back",
    "home": "Home",
    "enter": "66",
}

BOUNDS_RE = re.compile(r"\[(-?\d+),(-?\d+)\]\[(-?\d+),(-?\d+)\]")


@dataclass
class Toolchain:
    project_root: Path
    sdk_home: str
    jbr_bin: str
    hvigorw: str
    ohpm: str
    hdc: str
    emulator: str


@dataclass
class HdcTarget:
    serial: str
    transport: str
    state: str
    raw: str


@dataclass
class UiNode:
    type: str
    text: str
    hint: str
    clickable: bool
    bounds: tuple[int, int, int, int]
    children_types: list[str]
    children_texts: list[str]
    raw_attrs: dict[str, Any]

    @property
    def width(self) -> int:
        return self.bounds[2] - self.bounds[0]

    @property
    def height(self) -> int:
        return self.bounds[3] - self.bounds[1]

    @property
    def center(self) -> tuple[int, int]:
        return (self.bounds[0] + self.bounds[2]) // 2, (self.bounds[1] + self.bounds[3]) // 2


def find_project_root() -> Path:
    root = Path(__file__).resolve().parents[4]
    if not (root / "oh-package.json5").is_file() or not (root / "build-profile.json5").is_file():
        raise RuntimeError(
            f"Resolved project root {root} is missing oh-package.json5 or build-profile.json5"
        )
    return root


def _first_existing(candidates: list[Path | str | None]) -> str:
    for c in candidates:
        if not c:
            continue
        p = Path(str(c)).expanduser()
        if p.exists():
            return str(p)
    return ""


def resolve_tools() -> Toolchain:
    root = find_project_root()
    sdk_home = _first_existing([
        os.environ.get("DEVECO_SDK_HOME"),
        r"D:\Huawei\DevEcoStudio\sdk",
        r"C:\Program Files\Huawei\DevEco Studio\sdk",
        "/Applications/DevEco-Studio.app/Contents/sdk",
        Path.home() / "Library/Huawei/Sdk",
    ])

    java_home_bin = Path(os.environ["JAVA_HOME"]) / "bin" if os.environ.get("JAVA_HOME") else None
    jbr_bin = _first_existing([
        os.environ.get("DEVECO_JBR_BIN"),
        r"D:\Huawei\DevEcoStudio\jbr\bin",
        r"C:\Program Files\Huawei\DevEco Studio\jbr\bin",
        "/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin",
        java_home_bin,
    ])
    if not jbr_bin:
        java_which = shutil.which("java")
        if java_which:
            jbr_bin = str(Path(java_which).resolve().parent)

    hvigorw = _first_existing([
        os.environ.get("HVIGOR_PATH"),
        os.environ.get("HVIGORW"),
        r"D:\Huawei\DevEcoStudio\tools\hvigor\bin\hvigorw.js",
        r"C:\Program Files\Huawei\DevEco Studio\tools\hvigor\bin\hvigorw.js",
        "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw.js",
        shutil.which("hvigorw"),
    ])

    ohpm = _first_existing([
        os.environ.get("OHPM_PATH"),
        r"D:\Huawei\DevEcoStudio\tools\ohpm\bin\ohpm.bat",
        r"C:\Program Files\Huawei\DevEco Studio\tools\ohpm\bin\ohpm.bat",
        "/Applications/DevEco-Studio.app/Contents/tools/ohpm/bin/ohpm",
        shutil.which("ohpm"),
    ])

    hdc = _first_existing([
        os.environ.get("HDC"),
        os.environ.get("HDC_PATH"),
        r"D:\Huawei\DevEcoStudio\sdk\default\openharmony\toolchains\hdc.exe",
        r"C:\Program Files\Huawei\DevEco Studio\sdk\default\openharmony\toolchains\hdc.exe",
        "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc",
        Path.home() / "Library/Huawei/Sdk/openharmony/toolchains/hdc",
        shutil.which("hdc"),
    ])

    emulator = _first_existing([
        os.environ.get("DEVECO_EMULATOR"),
        r"D:\Huawei\DevEcoStudio\tools\emulator\Emulator.exe",
        r"C:\Program Files\Huawei\DevEco Studio\tools\emulator\Emulator.exe",
        "/Applications/DevEco-Studio.app/Contents/tools/emulator/Emulator",
        shutil.which("Emulator"),
    ])

    return Toolchain(
        project_root=root,
        sdk_home=sdk_home,
        jbr_bin=jbr_bin,
        hvigorw=hvigorw,
        ohpm=ohpm,
        hdc=hdc,
        emulator=emulator,
    )


def build_env(tools: Toolchain) -> dict[str, str]:
    env = os.environ.copy()
    if tools.sdk_home:
        env["DEVECO_SDK_HOME"] = tools.sdk_home
    if tools.jbr_bin:
        env["PATH"] = f"{tools.jbr_bin}{os.pathsep}{env.get('PATH', '')}"
        jbr_root = str(Path(tools.jbr_bin).parent)
        env["JAVA_HOME"] = jbr_root
    return env


def run_cmd(
    cmd: list[str],
    *,
    cwd: Path | None = None,
    env: dict[str, str] | None = None,
    timeout: int = 120,
    capture: bool = True,
) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        cmd,
        cwd=str(cwd) if cwd else None,
        env=env,
        timeout=timeout,
        text=True,
        encoding="utf-8",
        errors="replace",
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.STDOUT if capture else None,
    )


def run_hdc(
    tools: Toolchain,
    target: str | None,
    args: list[str],
    *,
    timeout: int = 60,
) -> subprocess.CompletedProcess[str]:
    if not tools.hdc:
        raise RuntimeError("hdc binary not found. Set HDC or install DevEco Studio.")
    cmd = [tools.hdc]
    if target:
        cmd.extend(["-t", target])
    cmd.extend(args)
    return run_cmd(cmd, cwd=tools.project_root, timeout=timeout, capture=True)


def list_hdc_targets(tools: Toolchain) -> tuple[list[HdcTarget], list[tuple[str, str]]]:
    res = run_hdc(tools, None, ["list", "targets", "-v"], timeout=15)
    if res.returncode != 0:
        raise RuntimeError(f"hdc list targets -v failed ({res.returncode}): {res.stdout.strip()}")

    valid: list[HdcTarget] = []
    excluded: list[tuple[str, str]] = []
    for raw_line in res.stdout.splitlines():
        line = raw_line.strip()
        if not line or line == "[Empty]":
            continue
        tokens = re.split(r"\s+", line)
        serial = tokens[0]
        upper_tokens = [t.upper() for t in tokens]
        transport = tokens[1] if len(tokens) > 1 else ""
        state = tokens[2] if len(tokens) > 2 else ""

        if "UART" in upper_tokens or re.match(r"^COM\d+$", serial, re.IGNORECASE):
            excluded.append((line, "UART/COM port"))
            continue
        if any(bad in upper_tokens for bad in ("OFFLINE", "UNAUTHORIZED")):
            excluded.append((line, f"device state={state or 'unavailable'}"))
            continue
        valid.append(HdcTarget(serial=serial, transport=transport, state=state, raw=line))
    return valid, excluded


def resolve_target(tools: Toolchain, explicit: str | None) -> str:
    valid, excluded = list_hdc_targets(tools)
    valid_serials = [t.serial for t in valid]
    if explicit:
        if explicit not in valid_serials:
            msg = [f"Requested target '{explicit}' is not in valid online hdc targets."]
            msg.append(f"Valid targets: {valid_serials or 'none'}")
            if excluded:
                msg.append("Excluded entries: " + "; ".join(f"{r} ({why})" for r, why in excluded))
            raise RuntimeError("\n".join(msg))
        return explicit

    if len(valid) == 1:
        return valid[0].serial
    if len(valid) == 0:
        hint = "Run 'emulator-start --name eli5_emulator' or connect a HarmonyOS device via USB."
        ex_msg = ""
        if excluded:
            ex_msg = f" (ignored non-Harmony/offline entries: {len(excluded)})"
        raise RuntimeError(f"No valid online HarmonyOS targets found{ex_msg}. {hint}")

    lines = ["Multiple valid HarmonyOS targets detected; re-run with --target <serial>:"]
    for t in valid:
        lines.append(f"  - {t.serial} ({t.transport} {t.state})")
    sys.stderr.write("\n".join(lines) + "\n")
    sys.exit(2)


def ensure_hypium(tools: Toolchain, *, auto_install: bool = True) -> Path:
    hypium_dir = tools.project_root / "oh_modules" / "@ohos" / "hypium"
    if hypium_dir.is_dir():
        return hypium_dir
    if not auto_install:
        raise RuntimeError(f"Missing {hypium_dir}. Run `ohpm install` or re-run with --auto-deps.")
    if not tools.ohpm:
        raise RuntimeError(f"Missing {hypium_dir} and ohpm binary not found.")

    print(f"[deps] Missing {hypium_dir}; running ohpm install...")
    cmd = ["cmd", "/c", tools.ohpm, "install"] if os.name == "nt" and tools.ohpm.lower().endswith((".bat", ".cmd")) else [tools.ohpm, "install"]
    res = run_cmd(cmd, cwd=tools.project_root, env=build_env(tools), timeout=300, capture=False)
    if res.returncode != 0 or not hypium_dir.is_dir():
        raise RuntimeError(f"ohpm install failed (exit={res.returncode}) or {hypium_dir} still missing.")
    return hypium_dir


def unique_remote_path(kind: str, ext: str) -> str:
    ts = dt.datetime.now().strftime("%Y%m%d_%H%M%S")
    return f"{REMOTE_TMP_PREFIX}{kind}_{ts}_{uuid.uuid4().hex[:8]}.{ext}"


def remove_remote_file(tools: Toolchain, target: str, remote_path: str) -> None:
    try:
        run_hdc(tools, target, ["shell", "rm", "-f", remote_path], timeout=15)
    except Exception:
        pass


def parse_layout_json(raw_text: str) -> Any:
    try:
        return json.loads(raw_text, strict=False)
    except json.JSONDecodeError:
        for ch in ("}", "]"):
            idx = raw_text.rfind(ch)
            if idx != -1:
                try:
                    return json.loads(raw_text[: idx + 1], strict=False)
                except json.JSONDecodeError:
                    continue
        raise


def dump_layout(
    tools: Toolchain,
    target: str,
    local_out: Path | None = None,
    *,
    retries: int = 3,
) -> tuple[Any, Path | None]:
    last_err: Exception | None = None
    for attempt in range(1, retries + 1):
        remote = unique_remote_path("layout", "json")
        tmp_dir: tempfile.TemporaryDirectory[str] | None = None
        if local_out is not None:
            local_out.parent.mkdir(parents=True, exist_ok=True)
            dest = local_out
        else:
            tmp_dir = tempfile.TemporaryDirectory()
            dest = Path(tmp_dir.name) / "layout.json"

        try:
            res_dump = run_hdc(tools, target, ["shell", "uitest", "dumpLayout", "-p", remote], timeout=25)
            if res_dump.returncode != 0:
                raise RuntimeError(f"uitest dumpLayout failed: {res_dump.stdout.strip()}")
            res_recv = run_hdc(tools, target, ["file", "recv", remote, str(dest.resolve())], timeout=25)
            if res_recv.returncode != 0 or not dest.is_file() or dest.stat().st_size < 10:
                raise RuntimeError(f"hdc file recv failed: {res_recv.stdout.strip()}")
            raw = dest.read_text(encoding="utf-8", errors="replace")
            data = parse_layout_json(raw)
            return data, (local_out if local_out is not None else None)
        except Exception as exc:
            last_err = exc
            if attempt < retries:
                time.sleep(0.8)
        finally:
            remove_remote_file(tools, target, remote)
            if tmp_dir is not None:
                tmp_dir.cleanup()

    raise RuntimeError(f"Failed to dump layout after {retries} attempts: {last_err}")


def capture_screenshot(tools: Toolchain, target: str, local_out: Path) -> Path:
    local_out.parent.mkdir(parents=True, exist_ok=True)
    remote_png = unique_remote_path("shot", "png")
    try:
        res_cap = run_hdc(tools, target, ["shell", "uitest", "screenCap", "-p", remote_png], timeout=25)
        if res_cap.returncode == 0:
            res_recv = run_hdc(tools, target, ["file", "recv", remote_png, str(local_out.resolve())], timeout=25)
            if res_recv.returncode == 0 and local_out.is_file() and local_out.stat().st_size > 1024:
                header = local_out.read_bytes()[:8]
                if header == b"\x89PNG\r\n\x1a\n":
                    return local_out
    finally:
        remove_remote_file(tools, target, remote_png)

    # Fallback: snapshot_display (outputs JPEG/PNG)
    remote_jpg = unique_remote_path("shot", "jpeg")
    try:
        res_snap = run_hdc(tools, target, ["shell", "snapshot_display", "-f", remote_jpg], timeout=25)
        if res_snap.returncode == 0:
            res_recv = run_hdc(tools, target, ["file", "recv", remote_jpg, str(local_out.resolve())], timeout=25)
            if res_recv.returncode == 0 and local_out.is_file() and local_out.stat().st_size > 1024:
                header = local_out.read_bytes()[:4]
                if header.startswith(b"\x89PNG") or header.startswith(b"\xff\xd8"):
                    return local_out
    finally:
        remove_remote_file(tools, target, remote_jpg)

    raise RuntimeError(f"Screenshot capture failed for {local_out}")


def parse_bounds(bounds_str: str) -> tuple[int, int, int, int] | None:
    if not bounds_str:
        return None
    m = BOUNDS_RE.match(bounds_str.strip())
    if not m:
        return None
    l, t, r, b = (int(m.group(1)), int(m.group(2)), int(m.group(3)), int(m.group(4)))
    if r <= l or b <= t:
        return None
    return (l, t, r, b)


def flatten_nodes(tree: Any) -> list[UiNode]:
    nodes: list[UiNode] = []

    def walk(obj: Any) -> None:
        if isinstance(obj, dict):
            at = obj.get("attributes") or {}
            b = parse_bounds(str(at.get("bounds") or ""))
            children = obj.get("children") or []
            c_types: list[str] = []
            c_texts: list[str] = []
            for ch in children:
                if isinstance(ch, dict):
                    cat = ch.get("attributes") or {}
                    c_types.append(str(cat.get("type") or ""))
                    c_texts.append(str(cat.get("text") or ""))
            if b is not None:
                clickable_val = str(at.get("clickable") or "").lower() == "true"
                nodes.append(
                    UiNode(
                        type=str(at.get("type") or ""),
                        text=str(at.get("text") or ""),
                        hint=str(at.get("hint") or ""),
                        clickable=clickable_val,
                        bounds=b,
                        children_types=c_types,
                        children_texts=c_texts,
                        raw_attrs=at,
                    )
                )
            for ch in children:
                walk(ch)
        elif isinstance(obj, list):
            for item in obj:
                walk(item)

    walk(tree)
    return nodes


def screen_dimensions(tree: Any, nodes: list[UiNode]) -> tuple[int, int]:
    if isinstance(tree, dict):
        root_b = parse_bounds(str((tree.get("attributes") or {}).get("bounds") or ""))
        if root_b is not None:
            return root_b[2] - root_b[0], root_b[3] - root_b[1]
    if not nodes:
        raise RuntimeError("Layout tree contains no bounded nodes to infer screen dimensions.")
    max_r = max(n.bounds[2] for n in nodes)
    max_b = max(n.bounds[3] for n in nodes)
    return max_r, max_b


def parse_region_filter(region: str, screen_w: int, screen_h: int) -> tuple[int, int, int, int]:
    presets = {
        "top-left": (0, 0, int(screen_w * 0.5), int(screen_h * 0.30)),
        "top-right": (int(screen_w * 0.5), 0, screen_w, int(screen_h * 0.30)),
        "bottom": (0, int(screen_h * 0.55), screen_w, screen_h),
        "left": (0, 0, int(screen_w * 0.5), screen_h),
        "right": (int(screen_w * 0.5), 0, screen_w, screen_h),
    }
    key = region.strip().lower()
    if key in presets:
        return presets[key]
    parts = [p.strip() for p in region.split(",")]
    if len(parts) == 4 and all(re.match(r"^-?\d+$", p) for p in parts):
        return (int(parts[0]), int(parts[1]), int(parts[2]), int(parts[3]))
    raise ValueError(f"Invalid --region '{region}'. Expected preset or l,t,r,b.")


def node_in_region(node: UiNode, region_box: tuple[int, int, int, int]) -> bool:
    cx, cy = node.center
    return region_box[0] <= cx <= region_box[2] and region_box[1] <= cy <= region_box[3]


def resolve_drawer_handle(nodes: list[UiNode], screen_w: int, screen_h: int) -> UiNode:
    drawer_open = any(n.text.strip() == "会话" for n in nodes)
    candidates: list[tuple[int, UiNode]] = []
    for n in nodes:
        if n.type not in {"Column", "Row", "Flex", "Button"}:
            continue
        if not n.clickable or n.text.strip() != "":
            continue
        l, t, r, b = n.bounds
        w, h = n.width, n.height
        if w < 24 or w > screen_w * 0.16 or h <= 0:
            continue
        ratio = w / h
        if not (0.65 <= ratio <= 1.50):
            continue
        if t >= screen_h * 0.25:
            continue
        if drawer_open and l < screen_w * 0.65:
            continue
        if not drawer_open and l > screen_w * 0.20:
            continue

        score = 0
        if len(n.children_types) == 2 and all(ct == "Row" for ct in n.children_types) and all(tx == "" for tx in n.children_texts):
            score += 100
        if n.type == "Column":
            score += 20
        score += max(0, 20 - abs(w - h))
        candidates.append((score, n))

    if not candidates:
        state = "open" if drawer_open else "closed"
        raise RuntimeError(f"Could not locate drawer handle in top bar (drawer_state={state}, screen={screen_w}x{screen_h}).")
    candidates.sort(key=lambda item: (-item[0], item[1].bounds[0], item[1].bounds[1]))
    return candidates[0][1]


def resolve_drawer_scrim(nodes: list[UiNode], screen_w: int, screen_h: int) -> tuple[int, int]:
    drawer_right = int(screen_w * 0.80)
    # Use actual HistoryDrawer right edge if visible in layout tree
    for n in nodes:
        w = n.width
        if n.bounds[0] == 0 and int(screen_w * 0.72) <= w <= int(screen_w * 0.86) and n.height >= int(screen_h * 0.85):
            drawer_right = n.bounds[2]
            break
    x = (drawer_right + screen_w) // 2
    y = int(screen_h * 0.55)
    return x, y


def find_matching_nodes(
    nodes: list[UiNode],
    screen_w: int,
    screen_h: int,
    *,
    text: str | None = None,
    exact: bool = False,
    node_type: str | None = None,
    hint: str | None = None,
    clickable_only: bool = False,
    region: str | None = None,
    near: str | None = None,
) -> list[UiNode]:
    region_box = parse_region_filter(region, screen_w, screen_h) if region else None
    matches: list[UiNode] = []
    for n in nodes:
        if clickable_only and not n.clickable:
            continue
        if node_type and n.type.lower() != node_type.lower():
            continue
        if hint is not None and hint not in n.hint:
            continue
        if text is not None:
            if exact:
                if n.text != text:
                    continue
            else:
                if text not in n.text:
                    continue
        if region_box and not node_in_region(n, region_box):
            continue
        matches.append(n)

    if near and matches:
        anchors = [n for n in nodes if near in n.text]
        if not anchors:
            raise RuntimeError(f"Anchor text '{near}' not found in current layout.")
        ax, ay = anchors[0].center
        matches.sort(key=lambda n: (n.center[0] - ax) ** 2 + (n.center[1] - ay) ** 2)

    return matches


def session_file_path(tools: Toolchain, evidence_dir: str | None) -> Path:
    if evidence_dir:
        return Path(evidence_dir) / "session.json"
    return tools.project_root / "out" / "verify" / ".active_session.json"


def load_session(path: Path) -> dict[str, Any]:
    if not path.is_file():
        return {}
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return {}


def save_session(path: Path, data: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def wake_and_unlock(tools: Toolchain, target: str) -> None:
    res_w = run_hdc(tools, target, ["shell", "power-shell", "wakeup"], timeout=15)
    if res_w.returncode != 0:
        raise RuntimeError(f"power-shell wakeup failed: {res_w.stdout.strip()}")
    res_m = run_hdc(tools, target, ["shell", "power-shell", "setmode", "602"], timeout=15)
    if res_m.returncode != 0:
        raise RuntimeError(f"power-shell setmode 602 failed: {res_m.stdout.strip()}")
    time.sleep(1.0)


def cmd_targets(tools: Toolchain, args: argparse.Namespace) -> int:
    valid, excluded = list_hdc_targets(tools)
    if args.json:
        payload = {
            "valid": [{"serial": t.serial, "transport": t.transport, "state": t.state} for t in valid],
            "excluded": [{"raw": r, "reason": why} for r, why in excluded],
        }
        print(json.dumps(payload, indent=2, ensure_ascii=False))
        return 0

    print("Valid HarmonyOS targets:")
    if not valid:
        print("  (none)")
    for t in valid:
        print(f"  - {t.serial}\t{t.transport}\t{t.state}")
    if excluded:
        print("Excluded entries:")
        for r, why in excluded:
            print(f"  - {r}  [{why}]")
    return 0


def cmd_emulator_start(tools: Toolchain, args: argparse.Namespace) -> int:
    valid, _ = list_hdc_targets(tools)
    if valid and not args.target:
        print(f"[emulator-start] Online target already available: {valid[0].serial} (leaving existing ownership untouched)")
        return 0
    if not tools.emulator:
        raise RuntimeError("Emulator binary not found. Set DEVECO_EMULATOR or install DevEco Studio.")

    sess_path = session_file_path(tools, args.evidence_dir)
    cmd = [tools.emulator, "-start", args.name]
    if args.no_window:
        cmd.append("-noWindow")

    print(f"[emulator-start] Starting emulator '{args.name}' detached...")
    kwargs: dict[str, Any] = {
        "stdin": subprocess.DEVNULL,
        "stdout": subprocess.DEVNULL,
        "stderr": subprocess.DEVNULL,
    }
    if os.name == "nt":
        kwargs["creationflags"] = subprocess.DETACHED_PROCESS | subprocess.CREATE_NEW_PROCESS_GROUP
    else:
        kwargs["start_new_session"] = True
    subprocess.Popen(cmd, **kwargs)

    sess = load_session(sess_path)
    sess["started_emulator"] = args.name
    sess["emulator_started_at"] = dt.datetime.now().isoformat(timespec="seconds")
    save_session(sess_path, sess)

    deadline = time.time() + args.wait
    target_serial = ""
    while time.time() < deadline:
        valid, _ = list_hdc_targets(tools)
        if valid:
            candidate = args.target if args.target and args.target in [v.serial for v in valid] else valid[0].serial
            boot_res = run_hdc(tools, candidate, ["shell", "param", "get", "bootevent.boot.completed"], timeout=10)
            if boot_res.returncode == 0 and "true" in boot_res.stdout.lower():
                ui_res = run_hdc(tools, candidate, ["shell", "uitest", "--version"], timeout=10)
                if ui_res.returncode == 0:
                    target_serial = candidate
                    break
        time.sleep(3.0)

    if not target_serial:
        raise RuntimeError(f"Emulator '{args.name}' did not become ready in hdc within {args.wait}s.")

    wake_and_unlock(tools, target_serial)
    sess["target"] = target_serial
    save_session(sess_path, sess)
    print(f"[emulator-start] Ready: {target_serial}", flush=True)

    if getattr(args, "hold", False):
        print("[emulator-start] Holding session open until emulator stops...", flush=True)
        try:
            while True:
                time.sleep(3.0)
                cur_valid, _ = list_hdc_targets(tools)
                if target_serial not in [t.serial for t in cur_valid]:
                    print(f"[emulator-start] Target {target_serial} offline; exiting hold.", flush=True)
                    break
        except KeyboardInterrupt:
            pass
    return 0


def cmd_build(tools: Toolchain, args: argparse.Namespace) -> int:
    if not tools.hvigorw:
        raise RuntimeError("hvigorw.js not found. Set HVIGOR_PATH or install DevEco Studio.")
    node_bin = shutil.which("node") or "node"
    ensure_hypium(tools, auto_install=True)
    env = build_env(tools)

    print("[build] Building entry default signed HAP...")
    cmd_main = [node_bin, tools.hvigorw, "--no-daemon", "--mode", "module", "-p", "product=default", "assembleHap"]
    res_main = run_cmd(cmd_main, cwd=tools.project_root, env=env, timeout=900, capture=False)
    if res_main.returncode != 0:
        raise RuntimeError(f"Main HAP build failed with exit code {res_main.returncode}")

    default_hap = tools.project_root / DEFAULT_HAP
    if not default_hap.is_file():
        raise RuntimeError(f"Expected signed HAP missing: {default_hap}")
    print(f"[build] OK: {default_hap} ({default_hap.stat().st_size} bytes)")

    if not args.skip_ohos_test:
        print("[build] Building entry@ohosTest signed HAP...")
        cmd_test = [
            node_bin,
            tools.hvigorw,
            "--no-daemon",
            "--mode",
            "module",
            "-p",
            "product=default",
            "-p",
            "module=entry@ohosTest",
            "assembleHap",
        ]
        res_test = run_cmd(cmd_test, cwd=tools.project_root, env=env, timeout=900, capture=False)
        if res_test.returncode != 0:
            raise RuntimeError(f"ohosTest HAP build failed with exit code {res_test.returncode}")
        test_hap = tools.project_root / TEST_HAP
        if not test_hap.is_file():
            raise RuntimeError(f"Expected signed test HAP missing: {test_hap}")
        print(f"[build] OK: {test_hap} ({test_hap.stat().st_size} bytes)")

    return 0


def cmd_install(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    default_hap = tools.project_root / DEFAULT_HAP
    if not default_hap.is_file():
        raise RuntimeError(f"Missing {default_hap}. Run `build` first.")

    print(f"[install] Installing {default_hap.name} to {target}...")
    res1 = run_hdc(tools, target, ["install", "-r", str(default_hap.resolve())], timeout=180)
    print(res1.stdout.strip())
    if res1.returncode != 0 or "fail" in res1.stdout.lower() and "successfully" not in res1.stdout.lower():
        raise RuntimeError(f"Failed to install {default_hap}: {res1.stdout.strip()}")

    if not args.skip_ohos_test:
        test_hap = tools.project_root / TEST_HAP
        if not test_hap.is_file():
            raise RuntimeError(f"Missing {test_hap}. Run `build` first.")
        print(f"[install] Installing {test_hap.name} to {target}...")
        res2 = run_hdc(tools, target, ["install", "-r", str(test_hap.resolve())], timeout=180)
        print(res2.stdout.strip())
        if res2.returncode != 0 or "fail" in res2.stdout.lower() and "successfully" not in res2.stdout.lower():
            raise RuntimeError(f"Failed to install {test_hap}: {res2.stdout.strip()}")

    return 0


def cmd_wake(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    wake_and_unlock(tools, target)
    print(f"[wake] Screen woken and unlocked on {target}")
    return 0


def cmd_launch(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    wake_and_unlock(tools, target)

    run_hdc(tools, target, ["shell", "aa", "force-stop", BUNDLE], timeout=20)
    time.sleep(1.0)
    res = run_hdc(tools, target, ["shell", "aa", "start", "-a", ABILITY, "-b", BUNDLE], timeout=20)
    if res.returncode != 0:
        raise RuntimeError(f"aa start failed: {res.stdout.strip()}")

    deadline = time.time() + args.wait
    last_texts: list[str] = []
    while time.time() < deadline:
        try:
            tree, _ = dump_layout(tools, target, retries=1)
            nodes = flatten_nodes(tree)
            last_texts = [n.text.strip() for n in nodes if n.text.strip()]
            joined = " | ".join(last_texts)
            if any(marker in joined for marker in READY_UI_MARKERS):
                sess_path = session_file_path(tools, args.evidence_dir)
                sess = load_session(sess_path)
                sess["target"] = target
                sess["bundle"] = BUNDLE
                sess["launched_at"] = dt.datetime.now().isoformat(timespec="seconds")
                save_session(sess_path, sess)
                print(f"[launch] {BUNDLE}/{ABILITY} ready on {target}")
                return 0
        except Exception:
            pass
        time.sleep(1.5)

    raise RuntimeError(
        f"Timed out waiting {args.wait}s for {BUNDLE} UI markers ({READY_UI_MARKERS}). "
        f"Last visible texts: {last_texts[:12]}"
    )


def cmd_doctor(tools: Toolchain, args: argparse.Namespace) -> int:
    checks: list[dict[str, Any]] = []

    def add(name: str, ok: bool, detail: str) -> None:
        checks.append({"name": name, "ok": ok, "detail": detail})

    add(
        "toolchain",
        all(bool(x) for x in (tools.sdk_home, tools.jbr_bin, tools.hvigorw, tools.ohpm, tools.hdc)),
        f"sdk={tools.sdk_home or 'MISSING'}, jbr={tools.jbr_bin or 'MISSING'}, hdc={tools.hdc or 'MISSING'}",
    )
    hypium_dir = tools.project_root / "oh_modules" / "@ohos" / "hypium"
    add("hypium", hypium_dir.is_dir(), str(hypium_dir))

    default_hap = tools.project_root / DEFAULT_HAP
    test_hap = tools.project_root / TEST_HAP
    add(
        "signed_haps",
        default_hap.is_file() and test_hap.is_file(),
        f"default={default_hap.is_file()}, ohosTest={test_hap.is_file()}",
    )

    target = ""
    try:
        target = resolve_target(tools, args.target)
        add("target", True, target)
    except SystemExit:
        add("target", False, "multiple targets found; pass --target")
    except Exception as exc:
        add("target", False, str(exc))

    if target:
        bm_res = run_hdc(tools, target, ["shell", "bm", "dump", "-n", BUNDLE], timeout=20)
        bm_out = bm_res.stdout
        installed = bm_res.returncode == 0 and BUNDLE in bm_out and "versionName" in bm_out
        ver_match = re.search(r'"versionName"\s*:\s*"([^"]+)"', bm_out)
        code_match = re.search(r'"versionCode"\s*:\s*(\d+)', bm_out)
        ver_str = f"{ver_match.group(1) if ver_match else '?'} ({code_match.group(1) if code_match else '?'})"
        add("package_installed", installed, f"version={ver_str}" if installed else bm_out.strip()[:160])

        ps_res = run_hdc(tools, target, ["shell", "pidof", BUNDLE], timeout=15)
        pid = ps_res.stdout.strip()
        if not pid:
            ps2 = run_hdc(tools, target, ["shell", "ps", "-ef"], timeout=15)
            lines = [ln for ln in ps2.stdout.splitlines() if BUNDLE in ln]
            pid = lines[0].strip() if lines else ""
        add("process_running", bool(pid), f"pid/proc={pid}" if pid else "process not running")

        try:
            tree, _ = dump_layout(tools, target, retries=2)
            nodes = flatten_nodes(tree)
            w, h = screen_dimensions(tree, nodes)
            texts = [n.text.strip() for n in nodes if n.text.strip()]
            joined = " | ".join(texts)
            ui_ok = any(m in joined for m in READY_UI_MARKERS)
            add("live_ui", ui_ok, f"screen={w}x{h}, sample={texts[:6]}")
        except Exception as exc:
            add("live_ui", False, str(exc))

    overall = all(c["ok"] for c in checks)
    if args.json:
        print(json.dumps({"ok": overall, "checks": checks}, indent=2, ensure_ascii=False))
    else:
        for c in checks:
            tag = "PASS" if c["ok"] else "FAIL"
            print(f"[{tag}] {c['name']}: {c['detail']}")
        print(f"Doctor summary: {'HEALTHY' if overall else 'UNHEALTHY'}")
    return 0 if overall else 1


def cmd_test(tools: Toolchain, args: argparse.Namespace) -> int:
    ensure_hypium(tools, auto_install=args.auto_deps)
    target = resolve_target(tools, args.target)
    wake_and_unlock(tools, target)

    requested = args.suite.strip()
    suite = SUITE_ALIASES.get(requested.lower(), requested)
    if suite != requested:
        print(f"[test] Normalized suite '{requested}' -> '{suite}'")

    hdc_args = [
        "shell",
        "aa",
        "test",
        "-b",
        BUNDLE,
        "-m",
        TEST_MODULE,
        "-s",
        "unittest",
        "OpenHarmonyTestRunner",
    ]
    if suite.lower() != "all":
        hdc_args.extend(["-s", "class", suite])

    print(f"[test] Running aa test (suite={suite}) on {target}...")
    res = run_hdc(tools, target, hdc_args, timeout=300)
    output = res.stdout or ""
    print(output)

    if args.evidence_dir:
        ev_dir = Path(args.evidence_dir)
        ev_dir.mkdir(parents=True, exist_ok=True)
        log_path = ev_dir / f"aa_test_{suite}.log"
        log_path.write_text(output, encoding="utf-8")
        print(f"[test] Log saved: {log_path}")

    if "10106102" in output:
        raise RuntimeError("aa test failed with 10106102 (screen locked or asleep).")

    matches = re.findall(r"Tests run:\s*(\d+),\s*Failure:\s*(\d+),\s*Error:\s*(\d+)", output)
    if res.returncode != 0 or not matches:
        raise RuntimeError(f"aa test failed (exit={res.returncode}) or missing hypium summary line.")

    total_run = sum(int(m[0]) for m in matches)
    total_fail = sum(int(m[1]) for m in matches)
    total_err = sum(int(m[2]) for m in matches)
    if total_run <= 0 or total_fail > 0 or total_err > 0:
        raise RuntimeError(
            f"aa test assertion failed: Tests run={total_run}, Failure={total_fail}, Error={total_err}"
        )

    print(f"[test] PASS: Tests run={total_run}, Failure={total_fail}, Error={total_err}")
    return 0


def cmd_inspect(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    out_path = Path(args.out) if args.out else None
    tree, _ = dump_layout(tools, target, out_path)
    nodes = flatten_nodes(tree)
    w, h = screen_dimensions(tree, nodes)
    print(f"Screen: {w}x{h} | Nodes: {len(nodes)}")
    for idx, n in enumerate(nodes):
        if n.text.strip() or n.clickable or n.type in {"TextInput", "TextArea", "Button", "Toggle", "Radio"}:
            print(
                f"  [{idx:02d}] type={n.type:<12} clickable={str(n.clickable):<5} "
                f"bounds={n.bounds} center={n.center} text={n.text!r} hint={n.hint!r}"
            )
    return 0


def cmd_dump(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    out = Path(args.out)
    dump_layout(tools, target, out)
    print(f"[dump] Saved {out} ({out.stat().st_size} bytes)")
    return 0


def cmd_shot(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    out = Path(args.out)
    capture_screenshot(tools, target, out)
    print(f"[shot] Saved {out} ({out.stat().st_size} bytes)")
    return 0


def resolve_locator_xy(tools: Toolchain, target: str, args: argparse.Namespace) -> tuple[int, int, str]:
    max_scrolls = args.max_scrolls if getattr(args, "scroll_find", False) else 0
    for scroll_idx in range(max_scrolls + 1):
        tree, _ = dump_layout(tools, target)
        nodes = flatten_nodes(tree)
        w, h = screen_dimensions(tree, nodes)

        if getattr(args, "drawer_handle", False):
            node = resolve_drawer_handle(nodes, w, h)
            cx, cy = node.center
            return cx, cy, f"drawer-handle bounds={node.bounds}"

        if getattr(args, "drawer_scrim", False):
            cx, cy = resolve_drawer_scrim(nodes, w, h)
            return cx, cy, f"drawer-scrim ({cx},{cy})"

        matches = find_matching_nodes(
            nodes,
            w,
            h,
            text=getattr(args, "text", None),
            exact=getattr(args, "exact", False),
            node_type=getattr(args, "type", None),
            hint=getattr(args, "hint", None),
            clickable_only=getattr(args, "clickable", False),
            region=getattr(args, "region", None),
            near=getattr(args, "near", None),
        )
        idx = getattr(args, "index", 0)
        if matches and idx < len(matches):
            node = matches[idx]
            cx, cy = node.center
            return cx, cy, f"type={node.type} text={node.text!r} bounds={node.bounds}"

        if scroll_idx < max_scrolls:
            run_hdc(
                tools,
                target,
                ["shell", "uitest", "uiInput", "swipe", str(w // 2), str(int(h * 0.72)), str(w // 2), str(int(h * 0.30)), "500"],
                timeout=15,
            )
            time.sleep(1.0)

    raise RuntimeError(
        f"Locator failed to match any node (text={getattr(args, 'text', None)!r}, "
        f"type={getattr(args, 'type', None)!r}, region={getattr(args, 'region', None)!r})."
    )


def cmd_tap(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    cx, cy, desc = resolve_locator_xy(tools, target, args)
    res = run_hdc(tools, target, ["shell", "uitest", "uiInput", "click", str(cx), str(cy)], timeout=15)
    if res.returncode != 0:
        raise RuntimeError(f"uitest click failed: {res.stdout.strip()}")
    print(f"[tap] ({cx}, {cy}) <- {desc}")
    time.sleep(args.wait)
    return 0


def cmd_long_press(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    cx, cy, desc = resolve_locator_xy(tools, target, args)
    res = run_hdc(tools, target, ["shell", "uitest", "uiInput", "longClick", str(cx), str(cy)], timeout=15)
    if res.returncode != 0:
        raise RuntimeError(f"uitest longClick failed: {res.stdout.strip()}")
    print(f"[long-press] ({cx}, {cy}) <- {desc}")
    time.sleep(args.wait)
    return 0


def cmd_fill(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    if not args.type and not args.text and not args.hint:
        args.type = "TextInput"
    cx, cy, desc = resolve_locator_xy(tools, target, args)

    res_tap = run_hdc(tools, target, ["shell", "uitest", "uiInput", "click", str(cx), str(cy)], timeout=15)
    if res_tap.returncode != 0:
        raise RuntimeError(f"Failed to focus input at ({cx}, {cy}): {res_tap.stdout.strip()}")
    time.sleep(0.8)

    lines = args.value.splitlines() if args.multiline else [args.value]
    if not lines:
        lines = [""]
    for i, line in enumerate(lines):
        if line:
            remote_cmd = f"uitest uiInput inputText {cx} {cy} {shlex.quote(line)}"
            res_in = run_hdc(tools, target, ["shell", remote_cmd], timeout=20)
            if res_in.returncode != 0:
                raise RuntimeError(f"inputText failed on line {i + 1}: {res_in.stdout.strip()}")
            time.sleep(0.5)
        if args.multiline and i < len(lines) - 1:
            run_hdc(tools, target, ["shell", "uitest", "uiInput", "keyEvent", "66"], timeout=15)
            time.sleep(0.3)

    if args.hide_ime:
        run_hdc(tools, target, ["shell", "uitest", "uiInput", "keyEvent", "Back"], timeout=15)
        time.sleep(0.8)

    print(f"[fill] ({cx}, {cy}) len={len(args.value)} <- {desc}")
    time.sleep(args.wait)
    return 0


def cmd_key(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    code = KEY_CODE_MAP.get(args.code.strip().lower(), args.code.strip())
    res = run_hdc(tools, target, ["shell", "uitest", "uiInput", "keyEvent", code], timeout=15)
    if res.returncode != 0:
        raise RuntimeError(f"keyEvent {code} failed: {res.stdout.strip()}")
    print(f"[key] keyEvent {code}")
    time.sleep(args.wait)
    return 0


def cmd_swipe(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    tree, _ = dump_layout(tools, target)
    nodes = flatten_nodes(tree)
    w, h = screen_dimensions(tree, nodes)

    d = args.direction.lower()
    if d == "up":
        pts = (w // 2, int(h * 0.75), w // 2, int(h * 0.25))
    elif d == "down":
        pts = (w // 2, int(h * 0.28), w // 2, int(h * 0.78))
    elif d == "left":
        pts = (int(w * 0.85), h // 2, int(w * 0.15), h // 2)
    elif d == "right":
        pts = (int(w * 0.15), h // 2, int(w * 0.85), h // 2)
    else:
        raise ValueError(f"Unsupported swipe direction: {args.direction}")

    res = run_hdc(
        tools,
        target,
        ["shell", "uitest", "uiInput", "swipe", str(pts[0]), str(pts[1]), str(pts[2]), str(pts[3]), str(args.duration_ms)],
        timeout=20,
    )
    if res.returncode != 0:
        raise RuntimeError(f"swipe failed: {res.stdout.strip()}")
    print(f"[swipe] {d} {pts} (screen={w}x{h})")
    time.sleep(args.wait)
    return 0


def cmd_expect(tools: Toolchain, args: argparse.Namespace) -> int:
    target = resolve_target(tools, args.target)
    out_path = Path(args.out) if args.out else None
    deadline = time.time() + max(0.0, args.wait)
    last_err = ""
    while True:
        tree, _ = dump_layout(tools, target, out_path)
        nodes = flatten_nodes(tree)
        all_texts: list[str] = []
        for n in nodes:
            if n.text.strip():
                all_texts.append(n.text)
            if n.hint.strip():
                all_texts.append(n.hint)
        joined = "\n".join(all_texts)

        missing = [t for t in (args.text or []) if t not in joined]
        present_bad = [t for t in (args.absent or []) if t in joined]
        if not missing and not present_bad:
            print(
                f"[expect] PASS (required={args.text or []}, absent={args.absent or []})"
            )
            return 0

        last_err = f"missing={missing}, unexpected_present={present_bad}, sample={all_texts[:10]}"
        if time.time() >= deadline:
            raise RuntimeError(f"UI expectation failed: {last_err}")
        time.sleep(1.0)


def cmd_cleanup(tools: Toolchain, args: argparse.Namespace) -> int:
    sess_path = session_file_path(tools, args.evidence_dir)
    sess = load_session(sess_path)
    target: str | None = None
    try:
        target = resolve_target(tools, args.target or sess.get("target"))
    except BaseException:
        target = None

    if target:
        run_hdc(tools, target, ["shell", "aa", "force-stop", BUNDLE], timeout=20)
        run_hdc(tools, target, ["shell", "rm", "-f", f"{REMOTE_TMP_PREFIX}*"], timeout=20)
        chk = run_hdc(tools, target, ["shell", f"ls {REMOTE_TMP_PREFIX}* 2>/dev/null || true"], timeout=15)
        leftover = [ln.strip() for ln in chk.stdout.splitlines() if ln.strip() and "No such file" not in ln]
        if leftover:
            raise RuntimeError(f"Remote scratch files remained after cleanup: {leftover}")
        print(f"[cleanup] Force-stopped {BUNDLE} and verified remote scratch clean on {target}")
    else:
        print("[cleanup] No online hdc target; skipped remote device cleanup.")

    should_stop = False
    emu_name = sess.get("started_emulator") or "eli5_emulator"
    if args.stop_emulator:
        should_stop = True
    elif not args.keep_emulator and sess.get("started_emulator"):
        should_stop = True

    if should_stop:
        if not tools.emulator:
            raise RuntimeError("Cannot stop emulator: Emulator binary not found.")
        res = run_cmd([tools.emulator, "-stop", emu_name], timeout=60, capture=True)
        print(f"[cleanup] Stopped emulator '{emu_name}' (rc={res.returncode})")

    if args.evidence_dir:
        ev = Path(args.evidence_dir)
        if not ev.is_dir():
            raise RuntimeError(f"Evidence directory missing after cleanup: {ev}")
        files = sorted(p.name for p in ev.iterdir() if p.is_file())
        print(f"[cleanup] Preserved local evidence in {ev}: {files}")

    return 0


def add_locator_args(p: argparse.ArgumentParser) -> None:
    p.add_argument("--text", help="Substring (or exact with --exact) to match node text")
    p.add_argument("--exact", action="store_true", help="Match node text exactly")
    p.add_argument("--type", help="Match ArkUI component type (e.g. TextInput, TextArea, Button)")
    p.add_argument("--hint", help="Substring to match node placeholder/hint")
    p.add_argument("--clickable", action="store_true", help="Require clickable=true")
    p.add_argument("--region", help="Filter center within top-left|top-right|bottom|left|right|l,t,r,b")
    p.add_argument("--near", help="Sort candidates by proximity to anchor text")
    p.add_argument("--index", type=int, default=0, help="Pick Nth matching node (0-based)")
    p.add_argument("--scroll-find", action="store_true", help="Scroll down until locator matches")
    p.add_argument("--max-scrolls", type=int, default=6, help="Max swipes for --scroll-find")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description="yunkai-harmony verification driver")
    sub = parser.add_subparsers(dest="command", required=True)

    p_targets = sub.add_parser("targets", help="List filtered online HarmonyOS hdc targets")
    p_targets.add_argument("--json", action="store_true")

    p_emu = sub.add_parser("emulator-start", help="Start DevEco emulator if no valid target is online")
    p_emu.add_argument("--name", default="eli5_emulator")
    p_emu.add_argument("--wait", type=int, default=150)
    p_emu.add_argument("--no-window", action="store_true")
    p_emu.add_argument("--hold", action="store_true", help="Keep process alive while emulator runs (for job-object shells)")
    p_emu.add_argument("--target")
    p_emu.add_argument("--evidence-dir")

    p_build = sub.add_parser("build", help="Verify hypium and assemble signed default + ohosTest HAPs")
    p_build.add_argument("--skip-ohos-test", action="store_true")

    p_inst = sub.add_parser("install", help="Install signed default + ohosTest HAPs via hdc")
    p_inst.add_argument("--target")
    p_inst.add_argument("--skip-ohos-test", action="store_true")

    p_wake = sub.add_parser("wake", help="Wake and unlock device screen")
    p_wake.add_argument("--target")

    p_launch = sub.add_parser("launch", help="Force-stop, launch EntryAbility, and wait for UI")
    p_launch.add_argument("--target")
    p_launch.add_argument("--wait", type=int, default=20)
    p_launch.add_argument("--evidence-dir")

    p_doc = sub.add_parser("doctor", help="Read-only health check for toolchain, app, and live UI")
    p_doc.add_argument("--target")
    p_doc.add_argument("--json", action="store_true")

    p_test = sub.add_parser("test", help="Run ohosTest suite via aa test")
    p_test.add_argument("--target")
    p_test.add_argument("--suite", default="logicTest")
    p_test.add_argument("--evidence-dir")
    p_test.add_argument("--auto-deps", action="store_true")

    p_insp = sub.add_parser("inspect", help="Dump layout tree and print visible/interactive nodes")
    p_insp.add_argument("--target")
    p_insp.add_argument("--out")

    p_dump = sub.add_parser("dump", help="Save unique-temp dumpLayout JSON locally")
    p_dump.add_argument("--target")
    p_dump.add_argument("--out", required=True)

    p_shot = sub.add_parser("shot", help="Capture unique-temp screenshot PNG locally")
    p_shot.add_argument("--target")
    p_shot.add_argument("--out", required=True)

    p_tap = sub.add_parser("tap", help="Tap a dynamically located UI node")
    p_tap.add_argument("--target")
    p_tap.add_argument("--drawer-handle", action="store_true")
    p_tap.add_argument("--drawer-scrim", action="store_true")
    p_tap.add_argument("--wait", type=float, default=1.2)
    add_locator_args(p_tap)

    p_lp = sub.add_parser("long-press", help="Long-press a dynamically located UI node")
    p_lp.add_argument("--target")
    p_lp.add_argument("--wait", type=float, default=1.2)
    add_locator_args(p_lp)

    p_fill = sub.add_parser("fill", help="Focus and type text into a dynamically located field")
    p_fill.add_argument("--target")
    p_fill.add_argument("--value", required=True)
    p_fill.add_argument("--multiline", action="store_true")
    p_fill.add_argument("--hide-ime", action="store_true")
    p_fill.add_argument("--wait", type=float, default=0.8)
    add_locator_args(p_fill)

    p_key = sub.add_parser("key", help="Send uitest keyEvent (Back, Home, Enter, or keycode)")
    p_key.add_argument("--target")
    p_key.add_argument("--code", required=True)
    p_key.add_argument("--wait", type=float, default=1.0)

    p_swipe = sub.add_parser("swipe", help="Swipe relative to live screen dimensions")
    p_swipe.add_argument("--target")
    p_swipe.add_argument("--direction", required=True, choices=["up", "down", "left", "right"])
    p_swipe.add_argument("--duration-ms", type=int, default=500)
    p_swipe.add_argument("--wait", type=float, default=1.0)

    p_exp = sub.add_parser("expect", help="Assert required/absent texts in live layout dump")
    p_exp.add_argument("--target")
    p_exp.add_argument("--text", action="append")
    p_exp.add_argument("--absent", action="append")
    p_exp.add_argument("--wait", type=float, default=3.0)
    p_exp.add_argument("--out")

    p_clean = sub.add_parser("cleanup", help="Stop app/emulator if owned and clean remote tmp while preserving evidence")
    p_clean.add_argument("--target")
    p_clean.add_argument("--evidence-dir")
    p_clean.add_argument("--stop-emulator", action="store_true")
    p_clean.add_argument("--keep-emulator", action="store_true")

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    tools = resolve_tools()
    dispatch = {
        "targets": cmd_targets,
        "emulator-start": cmd_emulator_start,
        "build": cmd_build,
        "install": cmd_install,
        "wake": cmd_wake,
        "launch": cmd_launch,
        "doctor": cmd_doctor,
        "test": cmd_test,
        "inspect": cmd_inspect,
        "dump": cmd_dump,
        "shot": cmd_shot,
        "tap": cmd_tap,
        "long-press": cmd_long_press,
        "fill": cmd_fill,
        "key": cmd_key,
        "swipe": cmd_swipe,
        "expect": cmd_expect,
        "cleanup": cmd_cleanup,
    }
    try:
        return dispatch[args.command](tools, args)
    except SystemExit:
        raise
    except Exception as exc:
        sys.stderr.write(f"[ERROR] {exc}\n")
        return 1


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Token Monitor MCP App server for Google Antigravity (macOS & Linux).

Zero external dependencies — uses only the Python 3 standard library.
Speaks newline-delimited JSON-RPC 2.0 over stdio.
"""

from __future__ import annotations

import datetime as dt
import json
import re
import sys
from pathlib import Path

APP_URI = "ui://token-monitor/app.html"
SCRIPT_DIR = Path(__file__).resolve().parent
PLUGIN_ROOT = SCRIPT_DIR.parent
UI_DIR = PLUGIN_ROOT / "ui"
BRAIN_DIR = Path.home() / ".gemini" / "antigravity" / "brain"

RE_MODEL = re.compile(r'"model"\s*:\s*"([^"]*)"')
RE_IN = re.compile(r'"input_tokens"\s*:\s*(\d+)')
RE_CACHE = re.compile(r'"cache_read_tokens"\s*:\s*(\d+)')
RE_OUT = re.compile(r'"output_tokens"\s*:\s*(\d+)')
RE_CREATED = re.compile(r'"created_at"\s*:\s*"([^"]*)"')
RE_SOURCEMAP = re.compile(r"//#\s*sourceMappingURL=.*$", re.MULTILINE)
RE_EXPORT = re.compile(r"export\s*\{([^}]+)\}\s*;?\s*$")


def format_model_name(raw: str) -> str:
    if not raw or not raw.strip():
        return "Desconocido"
    parts = [p for p in raw.split("-") if p and p != "tiered"]
    return " ".join(p[0].upper() + p[1:] for p in parts) or raw


def new_bucket() -> dict:
    return {
        "inputTokens": 0,
        "cacheReadTokens": 0,
        "outputTokens": 0,
        "totalTokens": 0,
        "calls": 0,
        "convSet": set(),
        "models": {},
    }


def add_to_bucket(
    bucket: dict,
    conv_id: str,
    model: str,
    in_tok: int,
    cache_tok: int,
    out_tok: int,
) -> None:
    total = in_tok + cache_tok + out_tok
    bucket["inputTokens"] += in_tok
    bucket["cacheReadTokens"] += cache_tok
    bucket["outputTokens"] += out_tok
    bucket["totalTokens"] += total
    bucket["calls"] += 1
    bucket["convSet"].add(conv_id)

    m = bucket["models"].get(model)
    if m is None:
        m = {
            "model": model,
            "displayName": format_model_name(model),
            "calls": 0,
            "inputTokens": 0,
            "cacheReadTokens": 0,
            "outputTokens": 0,
            "totalTokens": 0,
        }
        bucket["models"][model] = m
    m["calls"] += 1
    m["inputTokens"] += in_tok
    m["cacheReadTokens"] += cache_tok
    m["outputTokens"] += out_tok
    m["totalTokens"] += total


def finalize_bucket(bucket: dict) -> dict:
    by_model = sorted(
        bucket["models"].values(),
        key=lambda item: item["totalTokens"],
        reverse=True,
    )
    return {
        "inputTokens": bucket["inputTokens"],
        "cacheReadTokens": bucket["cacheReadTokens"],
        "outputTokens": bucket["outputTokens"],
        "totalTokens": bucket["totalTokens"],
        "calls": bucket["calls"],
        "conversations": len(bucket["convSet"]),
        "byModel": by_model,
    }


def parse_local_dt(ts: str) -> dt.datetime | None:
    try:
        iso = ts[:-1] + "+00:00" if ts.endswith("Z") else ts
        parsed = dt.datetime.fromisoformat(iso)
        if parsed.tzinfo is not None:
            return parsed.astimezone().replace(tzinfo=None)
        return parsed
    except Exception:
        return None


def get_token_stats() -> dict:
    now = dt.datetime.now()
    today_start = now.replace(hour=0, minute=0, second=0, microsecond=0)
    week_start = today_start - dt.timedelta(days=6)

    b_today = new_bucket()
    b_week = new_bucket()
    b_all = new_bucket()

    if BRAIN_DIR.is_dir():
        for conv_dir in BRAIN_DIR.iterdir():
            if not conv_dir.is_dir():
                continue
            t_path = conv_dir / ".system_generated" / "logs" / "transcript.jsonl"
            if not t_path.is_file():
                continue
            conv_id = conv_dir.name
            try:
                with t_path.open("r", encoding="utf-8", errors="replace") as fh:
                    for line in fh:
                        if '"PLANNER_RESPONSE"' not in line:
                            continue
                        m_in = RE_IN.search(line)
                        m_cache = RE_CACHE.search(line)
                        m_out = RE_OUT.search(line)
                        if not (m_in or m_cache or m_out):
                            continue

                        in_tok = int(m_in.group(1)) if m_in else 0
                        cache_tok = int(m_cache.group(1)) if m_cache else 0
                        out_tok = int(m_out.group(1)) if m_out else 0
                        m_mod = RE_MODEL.search(line)
                        model = m_mod.group(1) if (m_mod and m_mod.group(1)) else "unknown"

                        add_to_bucket(b_all, conv_id, model, in_tok, cache_tok, out_tok)

                        m_ts = RE_CREATED.search(line)
                        if m_ts:
                            local_dt = parse_local_dt(m_ts.group(1))
                            if local_dt is not None:
                                if local_dt >= week_start:
                                    add_to_bucket(b_week, conv_id, model, in_tok, cache_tok, out_tok)
                                if local_dt >= today_start:
                                    add_to_bucket(b_today, conv_id, model, in_tok, cache_tok, out_tok)
            except Exception as exc:
                sys.stderr.write(f"Error reading {t_path}: {exc}\n")

    return {
        "today": finalize_bucket(b_today),
        "week": finalize_bucket(b_week),
        "allTime": finalize_bucket(b_all),
        "updatedAt": now.strftime("%H:%M:%S"),
        "updatedIso": now.isoformat(),
    }


def _rewrite_export(match: re.Match) -> str:
    pairs = []
    for raw_item in match.group(1).split(","):
        item = raw_item.strip()
        if not item:
            continue
        if " as " in item:
            left, right = item.split(" as ", 1)
            pairs.append(f"{right.strip()}: {left.strip()}")
        else:
            pairs.append(f"{item}: {item}")
    return "const __EXT_APPS__ = { " + ", ".join(pairs) + " };"


def get_app_html() -> str:
    html = (UI_DIR / "app.html").read_text(encoding="utf-8")
    sdk_path = UI_DIR / "ext-apps.bundle.mjs"
    if "/*__EXT_APPS_SDK__*/" in html and sdk_path.is_file():
        sdk = sdk_path.read_text(encoding="utf-8")
        sdk = RE_SOURCEMAP.sub("", sdk)
        sdk = RE_EXPORT.sub(_rewrite_export, sdk)
        html = html.replace("/*__EXT_APPS_SDK__*/", sdk)
    return html


def write_rpc(payload: dict) -> None:
    sys.stdout.write(json.dumps(payload, separators=(",", ":"), ensure_ascii=False) + "\n")
    sys.stdout.flush()


def send_result(req_id, result: dict) -> None:
    write_rpc({"jsonrpc": "2.0", "id": req_id, "result": result})


def send_error(req_id, code: int, message: str) -> None:
    write_rpc({"jsonrpc": "2.0", "id": req_id, "error": {"code": code, "message": message}})


def main() -> None:
    for raw_line in sys.stdin:
        line = raw_line.lstrip("\ufeff").strip()
        if not line:
            continue
        try:
            req = json.loads(line)
        except Exception as exc:
            sys.stderr.write(f"Invalid JSON: {exc}\n")
            continue

        if "id" not in req:
            continue

        req_id = req["id"]
        method = str(req.get("method", ""))
        params = req.get("params") or {}

        try:
            if method == "initialize":
                proto = str(params.get("protocolVersion") or "2025-03-26")
                send_result(
                    req_id,
                    {
                        "protocolVersion": proto,
                        "capabilities": {"tools": {}, "resources": {}},
                        "serverInfo": {"name": "token-monitor", "version": "1.0.0"},
                    },
                )
            elif method == "ping":
                send_result(req_id, {})
            elif method == "tools/list":
                send_result(
                    req_id,
                    {
                        "tools": [
                            {
                                "name": "open_token_monitor",
                                "title": "Token Monitor",
                                "description": "Abre el visor compacto de consumo de tokens en el panel lateral.",
                                "inputSchema": {"type": "object", "properties": {}},
                                "_meta": {
                                    "ui": {"resourceUri": APP_URI},
                                    "com.google.antigravity/ui": {
                                        "entrypoints": [
                                            {"type": "aux_pane", "title": "Token Monitor"}
                                        ]
                                    },
                                },
                            },
                            {
                                "name": "get_token_stats",
                                "title": "Obtener estadísticas de tokens",
                                "description": "Lee las métricas actuales de consumo de tokens desde los transcripts locales.",
                                "inputSchema": {"type": "object", "properties": {}},
                                "_meta": {"ui": {"visibility": ["app"]}},
                            },
                        ]
                    },
                )
            elif method == "resources/list":
                send_result(
                    req_id,
                    {
                        "resources": [
                            {
                                "uri": APP_URI,
                                "name": "Token Monitor",
                                "description": "Interfaz gráfica compacta para monitoreo de tokens.",
                                "mimeType": "text/html;profile=mcp-app",
                                "_meta": {"ui": {"prefersBorder": False}},
                            }
                        ]
                    },
                )
            elif method == "resources/read":
                uri = str(params.get("uri", ""))
                if uri != APP_URI:
                    send_error(req_id, -32602, f"Unknown resource URI: {uri}")
                else:
                    send_result(
                        req_id,
                        {
                            "contents": [
                                {
                                    "uri": APP_URI,
                                    "mimeType": "text/html;profile=mcp-app",
                                    "text": get_app_html(),
                                }
                            ]
                        },
                    )
            elif method == "tools/call":
                tool_name = str(params.get("name", ""))
                if tool_name == "open_token_monitor":
                    stats = get_token_stats()
                    all_t = stats["allTime"]
                    summary = (
                        f"Token Monitor: Total {all_t['totalTokens']} tokens "
                        f"({all_t['calls']} turnos, {all_t['conversations']} chats)."
                    )
                    send_result(
                        req_id,
                        {
                            "content": [{"type": "text", "text": summary}],
                            "structuredContent": stats,
                        },
                    )
                elif tool_name == "get_token_stats":
                    stats = get_token_stats()
                    send_result(
                        req_id,
                        {
                            "content": [{"type": "text", "text": "OK"}],
                            "structuredContent": stats,
                        },
                    )
                else:
                    send_error(req_id, -32602, f"Unknown tool: {tool_name}")
            else:
                send_error(req_id, -32601, f"Method not found: {method}")
        except Exception as exc:
            sys.stderr.write(f"Handler error for {method}: {exc}\n")
            send_error(req_id, -32603, str(exc))


if __name__ == "__main__":
    main()

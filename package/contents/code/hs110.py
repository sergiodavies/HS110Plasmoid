#!/usr/bin/env python3
# SPDX-FileCopyrightText: 2026 Sergio Davies <sergio.davies@gmail.com>
# SPDX-License-Identifier: CC-BY-NC-SA-4.0
"""Minimal HS110 client for the Plasma widget.

Implements the TP-Link Smart Home protocol as documented by softScheck
(github.com/softScheck/tplink-smartplug): JSON over TCP port 9999,
"autokey" XOR cipher with initial key 171, 4-byte big-endian length prefix.

Usage:
  hs110.py status IP [IP ...]        -> JSON list, one entry per plug
  hs110.py set IP on [SECONDS]       -> switch on; if SECONDS > 0 the plug's
                                        own countdown switches it off again
  hs110.py set IP off                -> cancel any countdown, switch off
  hs110.py timer IP SECONDS          -> (re)arm the off-countdown; 0 cancels it
Every entry: {"ip","ok","on","on_time","power","energy_wh","countdown","alias","error"}
countdown is null or {"delay": s, "remain": s|null, "act": 0|1}.
"""
import json
import socket
import struct
import sys
from concurrent.futures import ThreadPoolExecutor

PORT = 9999
TIMEOUT = 2.0


def encrypt(text: str) -> bytes:
    key = 171
    out = bytearray(struct.pack(">I", len(text)))
    for ch in text.encode():
        key ^= ch
        out.append(key)
    return bytes(out)


def decrypt(data: bytes) -> str:
    key = 171
    out = bytearray()
    for b in data:
        out.append(key ^ b)
        key = b
    return out.decode(errors="replace")


def _recv_exact(sock, n):
    buf = b""
    while len(buf) < n:
        chunk = sock.recv(n - len(buf))
        if not chunk:
            raise ConnectionError("connection closed by plug")
        buf += chunk
    return buf


def query(ip: str, cmd: dict) -> dict:
    with socket.create_connection((ip, PORT), timeout=TIMEOUT) as s:
        s.sendall(encrypt(json.dumps(cmd)))
        (length,) = struct.unpack(">I", _recv_exact(s, 4))
        return json.loads(decrypt(_recv_exact(s, length)))


def _check(reply: dict, module: str, method: str):
    err = reply.get(module, {}).get(method, {}).get("err_code", 0)
    if err:
        raise RuntimeError(f"{module}.{method} returned err_code {err}")


# ---------- countdown (the plug's own timer) ----------
def get_countdown(ip: str):
    rules = query(ip, {"count_down": {"get_rules": {}}})["count_down"]["get_rules"].get("rule_list", [])
    for r in rules:
        if r.get("enable"):
            return {"delay": r.get("delay"), "remain": r.get("remain"), "act": r.get("act")}
    return None


def clear_countdown(ip: str):
    _check(query(ip, {"count_down": {"delete_all_rules": {}}}), "count_down", "delete_all_rules")


def arm_countdown(ip: str, seconds: int, act: int = 0):
    # The HS110 keeps only one countdown rule, so clear before adding.
    clear_countdown(ip)
    rule = {"enable": 1, "delay": int(seconds), "act": act, "name": "plasma widget"}
    _check(query(ip, {"count_down": {"add_rule": rule}}), "count_down", "add_rule")
    if get_countdown(ip) is None:
        raise RuntimeError("plug did not keep the countdown rule")


def relay(ip: str, on: bool):
    _check(query(ip, {"system": {"set_relay_state": {"state": 1 if on else 0}}}),
           "system", "set_relay_state")


# ---------- status ----------
def status(ip: str) -> dict:
    res = {"ip": ip, "ok": False, "on": False, "power": None, "energy_wh": None,
           "countdown": None, "on_time": None, "alias": "", "error": ""}
    try:
        info = query(ip, {"system": {"get_sysinfo": {}}})["system"]["get_sysinfo"]
        res["on"] = bool(info.get("relay_state", 0))
        res["alias"] = info.get("alias", "")
        if res["on"] and "on_time" in info:      # seconds since the relay closed
            res["on_time"] = int(info["on_time"])
        res["ok"] = True
    except Exception as e:
        res["error"] = str(e) or e.__class__.__name__
        return res
    try:
        rt = query(ip, {"emeter": {"get_realtime": {}}})["emeter"]["get_realtime"]
        if "power_mw" in rt:                      # HS110 hw v2+
            res["power"] = rt["power_mw"] / 1000.0
            res["energy_wh"] = float(rt.get("total_wh", 0))
        elif "power" in rt:                       # HS110 hw v1 (W, kWh)
            res["power"] = float(rt["power"])
            res["energy_wh"] = float(rt.get("total", 0)) * 1000.0
    except Exception:
        pass                                      # plug without a meter
    try:
        res["countdown"] = get_countdown(ip)
    except Exception:
        pass
    return res


def _with_status(ip, fn):
    try:
        fn()
        return status(ip)
    except Exception as e:
        r = status(ip)
        r["error"] = str(e) or e.__class__.__name__
        return r


def cmd_on(ip, seconds):
    relay(ip, True)
    if seconds > 0:
        try:
            arm_countdown(ip, seconds)
        except Exception:
            # Never leave a plug on indefinitely when a time limit was asked for.
            relay(ip, False)
            raise
    else:
        try:
            clear_countdown(ip)
        except Exception:
            pass


def cmd_off(ip):
    try:
        clear_countdown(ip)
    except Exception:
        pass
    relay(ip, False)


def cmd_timer(ip, seconds):
    if seconds > 0:
        arm_countdown(ip, seconds)
    else:
        clear_countdown(ip)


def main(argv):
    try:
        if len(argv) >= 3 and argv[1] == "status":
            ips = argv[2:]
            with ThreadPoolExecutor(max_workers=len(ips)) as pool:
                out = list(pool.map(status, ips))
        elif len(argv) in (4, 5) and argv[1] == "set" and argv[3] == "on":
            secs = int(argv[4]) if len(argv) == 5 else 0
            out = [_with_status(argv[2], lambda: cmd_on(argv[2], secs))]
        elif len(argv) == 4 and argv[1] == "set" and argv[3] == "off":
            out = [_with_status(argv[2], lambda: cmd_off(argv[2]))]
        elif len(argv) == 4 and argv[1] == "timer":
            secs = int(argv[3])
            out = [_with_status(argv[2], lambda: cmd_timer(argv[2], secs))]
        else:
            raise ValueError
    except ValueError:
        print(__doc__, file=sys.stderr)
        return 2
    print(json.dumps(out))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

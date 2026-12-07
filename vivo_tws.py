#!/usr/bin/env python3
"""vivo TWS earbud control over Bluetooth RFCOMM (vivo's GAIA-based protocol).

Verified on vivo TWS 4 (QCC3081). No third-party dependencies.

Human-readable commands:
  vivo-anc status | battery
  vivo-anc anc | transparency | off        (aliases: on/nc, tr/aware, normal)
  vivo-anc toggle [anc,transparency,off]    cycle through the given modes

Machine commands (print one JSON object, used by the Noctalia plugin):
  vivo-anc json status
  vivo-anc json set <key> <value>
      mode anc|off|transparency    anc-level 0-7    transparency 1|2
      eq 0|1|2|3|5                 game 0|1         wear-detection 0|1
      cycle 8|9|10|11              find 0|1
  vivo-anc json toggle [modes]

Env: VIVO_MAC (default: first connected device with "vivo" in its name),
     VIVO_CH (RFCOMM channel, default: cached / auto-detected).
"""
import fcntl, json, os, socket, subprocess, sys, time

GAIA, VIVO = 0x000A, 0x001B
MODES = {0: "anc", 1: "off", 2: "transparency"}
MODE_IDS = {v: k for k, v in MODES.items()}
ALIASES = {"anc": 0, "on": 0, "nc": 0, "off": 1, "normal": 1,
           "transparency": 2, "tr": 2, "aware": 2}
ANC_LEVELS = {3: "adaptive", 1: "mild", 0: "standard", 2: "deep", 5: "plane", 6: "metro", 7: "bus"}
TRANSPARENCY = {1: "standard", 2: "voice"}
EQ = {0: "standard", 1: "vocal", 2: "bass", 3: "treble", 5: "audiobook"}
CYCLE = {11: "all", 10: "anc_transparency", 8: "anc_off", 9: "transparency_off"}
DEVICE_STATE = {0: "disconnected", 1: "connected", 2: "active"}

RUNTIME = os.environ.get("XDG_RUNTIME_DIR") or "/tmp"
CACHE = os.path.join(os.environ.get("XDG_CACHE_HOME") or os.path.expanduser("~/.cache"),
                     "vivo-tws.json")


class Fail(Exception):
    pass


# ── device discovery ───────────────────────────────────────────────────────────

def bt(*args):
    try:
        return subprocess.run(["bluetoothctl", *args], capture_output=True,
                              text=True, timeout=5).stdout
    except (OSError, subprocess.TimeoutExpired):
        return ""


def find_device():
    """(mac, name, connected) of the earbuds, or (None, None, False)."""
    mac = os.environ.get("VIVO_MAC", "").strip()
    if mac:
        info = bt("info", mac)
        name = next((l.split(":", 1)[1].strip() for l in info.splitlines()
                     if l.strip().startswith("Name:")), mac)
        return mac, name, "Connected: yes" in info
    for line in bt("devices", "Connected").splitlines():
        parts = line.split(maxsplit=2)
        if len(parts) == 3 and "vivo" in parts[2].lower():
            return parts[1], parts[2], True
    for line in bt("devices", "Paired").splitlines():
        parts = line.split(maxsplit=2)
        if len(parts) == 3 and "vivo" in parts[2].lower():
            return parts[1], parts[2], False
    return None, None, False


def load_cache():
    try:
        with open(CACHE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {}


def save_cache(data):
    try:
        os.makedirs(os.path.dirname(CACHE), exist_ok=True)
        with open(CACHE, "w") as f:
            json.dump(data, f)
    except OSError:
        pass


# ── transport ──────────────────────────────────────────────────────────────────

def frame(ver, vendor, cmd, payload=b""):
    return bytes([0xFF, ver, 0x00, len(payload),
                  vendor >> 8, vendor & 0xFF, cmd >> 8, cmd & 0xFF]) + payload


class Buds:
    def __init__(self, mac, cache):
        self.buf = b""
        self.firmware = None
        self.s = None
        cached = cache.get("channels", {}).get(mac)
        env = os.environ.get("VIVO_CH")
        if env:
            chans = [int(env)]
        else:
            chans = ([cached] if cached else []) + [c for c in [11, 13] + list(range(1, 31))
                                                    if c != cached]
            chans = list(dict.fromkeys(chans))
        last_err = None
        for ch in chans:
            for attempt in range(2):
                s = socket.socket(socket.AF_BLUETOOTH, socket.SOCK_STREAM, socket.BTPROTO_RFCOMM)
                s.settimeout(4)
                try:
                    s.connect((mac, ch))
                except ConnectionRefusedError:
                    s.close()
                    break  # nothing listens on this channel
                except OSError as e:  # busy / host down: retry once
                    last_err = e
                    s.close()
                    time.sleep(0.5)
                    continue
                self.s = s
                if self.request(4, GAIA, 0x0300, timeout=2.5) is not None:
                    if cached != ch:
                        cache.setdefault("channels", {})[mac] = ch
                        save_cache(cache)
                    return
                s.close()
                self.s = None
                break
        raise Fail(f"control channel unreachable ({last_err})" if last_err
                   else "control channel unreachable")

    def close(self):
        if self.s:
            self.s.close()

    def _frames(self):
        while True:
            i = self.buf.find(b"\xff")
            if i < 0:
                self.buf = b""
                return
            b = self.buf[i:]
            if len(b) < 4:
                return
            flags = b[2]
            if flags & 0x02:  # 16-bit length
                if len(b) < 5:
                    return
                n, hdr = (b[3] << 8) | b[4], 9
            else:
                n, hdr = b[3], 8
            total = hdr + n + (1 if flags & 0x01 else 0)
            if len(b) < total:
                return
            f, self.buf = b[:total], b[total:]
            cmd = (f[hdr - 2] << 8) | f[hdr - 1]
            payload = f[hdr:hdr + n]
            if cmd == 0x8224:  # telemetry JSON, carries the firmware version
                self._telemetry(payload)
            yield cmd, payload

    def _telemetry(self, p):
        try:
            text = p[p.index(b"{"):].rstrip(b"\x00").decode("utf-8", "replace")
            v = json.loads(text).get("V", "")
            if "." in v:
                self.firmware = v.split("_")[0]
        except (ValueError, AttributeError):
            pass

    def request(self, ver, vendor, cmd, payload=b"", timeout=1.5):
        """Send a frame; return the payload of the reply (cmd | 0x8000), or None."""
        self.s.send(frame(ver, vendor, cmd, payload))
        want, end = cmd | 0x8000, time.time() + timeout
        while True:
            for c, p in self._frames():
                if c == want:
                    return p
            left = end - time.time()
            if left <= 0:
                return None
            self.s.settimeout(left)
            try:
                chunk = self.s.recv(4096)
            except socket.timeout:
                return None
            if not chunk:
                raise Fail("connection closed by earbuds")
            self.buf += chunk

    def q(self, cmd, payload=b""):
        p = self.request(3, VIVO, cmd, payload)
        return p if p and p[0] == 0 else None

    def set(self, cmd, payload):
        p = self.request(3, VIVO, cmd, payload)
        if p is None or p[0] != 0:
            raise Fail(f"earbuds did not accept command {cmd:04x}")
        return p

    # ── reads ──
    def noise(self):
        p = self.q(0x0230)
        if not p or len(p) < 2:
            return None
        return {"mode": p[1], "ancLevel": p[2] if len(p) > 2 else None,
                "transparency": p[3] if len(p) > 3 else None}

    def status(self):
        st = {}
        n = self.noise()
        if n:
            st["mode"] = MODES.get(n["mode"], n["mode"])
            st["ancLevel"] = n["ancLevel"]
            st["transparency"] = n["transparency"]

        p = self.request(4, VIVO, 0x0207)
        if p and len(p) >= 4 and p[0] == 0:
            chg = p[4] if len(p) > 4 else 0
            slot = lambda v, bit: {"level": v if v <= 100 else None, "charging": bool(chg & bit)}
            st["battery"] = {"left": slot(p[1], 1), "right": slot(p[2], 2), "case": slot(p[3], 4)}

        p = self.q(0x020D)
        if p and len(p) >= 2:
            f = p[1]
            ear = lambda case, worn: "worn" if f & worn else ("case" if f & case else "out")
            st["wear"] = {"left": ear(0x01, 0x04), "right": ear(0x02, 0x08)}

        p = self.q(0x0218)
        if p and len(p) >= 2:
            st["eq"] = p[1]
        p = self.q(0x0251)
        if p and len(p) >= 2:
            st["game"] = p[1] == 1
        p = self.q(0x0203)
        if p and len(p) >= 2:
            st["wearDetection"] = p[1] != 0
        p = self.q(0x0231, b"\x05")
        if p and len(p) >= 4 and p[1] == 5:
            st["cycle"] = p[2]
        p = self.q(0x0202)
        if p and len(p) >= 3:
            st["doubleTap"] = {"left": p[1], "right": p[2] & 0x0F}

        p = self.q(0x021B)
        if p and len(p) >= 2:
            try:
                n1 = p[1]
                st["model"] = p[2:2 + n1].decode(errors="replace")
                n2 = p[2 + n1]
                st["chip"] = p[3 + n1:3 + n1 + n2].decode(errors="replace")
            except IndexError:
                pass

        p = self.q(0x0249)
        if p:
            st["devices"] = parse_devices(p)
        if self.firmware:
            st["firmware"] = self.firmware
        return st


def parse_devices(p):
    devices, i = [], 2
    count = p[1] if len(p) > 1 else 0
    for _ in range(count):
        if i + 11 > len(p):
            break
        mac = ":".join(f"{b:02X}" for b in p[i:i + 6])
        state, nlen = p[i + 9], p[i + 10]
        name = p[i + 11:i + 11 + nlen].split(b"\x00")[0].decode("utf-8", "replace")
        devices.append({"mac": mac, "name": name, "state": DEVICE_STATE.get(state, "unknown")})
        i += 11 + nlen
    return devices


# ── actions ────────────────────────────────────────────────────────────────────

def lvl_of(n):
    v = n.get("ancLevel")
    return v if v in ANC_LEVELS else 3


def tr_of(n):
    v = n.get("transparency")
    return v if v in TRANSPARENCY else 1


def apply(b, key, value):
    v = str(value).strip().lower()
    if key == "mode":
        if v not in ALIASES:
            raise Fail(f"unknown mode {value}")
        n = b.noise() or {}
        b.set(0x0130, bytes([ALIASES[v], lvl_of(n), tr_of(n)]))
    elif key == "anc-level":
        lvl = int(v) if v.isdigit() else {n: k for k, n in ANC_LEVELS.items()}.get(v)
        if lvl not in ANC_LEVELS:
            raise Fail(f"unknown ANC level {value}")
        n = b.noise() or {}
        b.set(0x0130, bytes([0, lvl, tr_of(n)]))
    elif key == "transparency":
        t = int(v) if v.isdigit() else {n: k for k, n in TRANSPARENCY.items()}.get(v)
        if t not in TRANSPARENCY:
            raise Fail(f"unknown transparency type {value}")
        n = b.noise() or {}
        b.set(0x0130, bytes([2, lvl_of(n), t]))
    elif key == "eq":
        e = int(v) if v.isdigit() else {n: k for k, n in EQ.items()}.get(v)
        if e not in EQ:
            raise Fail(f"unknown EQ preset {value}")
        b.set(0x0118, bytes([e]))
    elif key in ("game", "wear-detection", "find"):
        on = v in ("1", "on", "true", "yes")
        if not on and v not in ("0", "off", "false", "no"):
            raise Fail(f"expected on/off, got {value}")
        cmd = {"game": 0x0151, "wear-detection": 0x0103, "find": 0x0120}[key]
        b.set(cmd, bytes([1 if on else 0]))
    elif key == "cycle":
        c = int(v) if v.isdigit() else {n: k for k, n in CYCLE.items()}.get(v)
        if c not in CYCLE:
            raise Fail(f"unknown long-press cycle {value}")
        b.set(0x0131, bytes([5, c, c]))
    else:
        raise Fail(f"unknown setting {key}")
    time.sleep(0.15)


def toggle(b, modes_arg):
    order = [ALIASES[m] for m in (modes_arg or "anc,transparency,off").split(",") if m in ALIASES]
    if not order:
        raise Fail("no valid modes to toggle")
    n = b.noise() or {}
    cur = n.get("mode")
    nxt = order[(order.index(cur) + 1) % len(order)] if cur in order else order[0]
    apply(b, "mode", MODES[nxt])


class Lock:
    """Serialise access: the earbuds accept a single RFCOMM client at a time."""

    def __enter__(self):
        self.f = open(os.path.join(RUNTIME, "vivo-tws.lock"), "w")
        end = time.time() + 20
        while True:
            try:
                fcntl.flock(self.f, fcntl.LOCK_EX | fcntl.LOCK_NB)
                return self
            except BlockingIOError:
                if time.time() > end:
                    raise Fail("another vivo-tws command is still running")
                time.sleep(0.1)

    def __exit__(self, *exc):
        self.f.close()


def session(fn):
    """Run fn(buds) under the lock; return the full status dict."""
    mac, name, connected = find_device()
    if not mac:
        return {"ok": True, "connected": False, "found": False}
    base = {"ok": True, "found": True, "mac": mac, "name": name, "connected": connected}
    if not connected:
        return base
    cache = load_cache()
    with Lock():
        b = Buds(mac, cache)
        try:
            if fn:
                fn(b)
            base.update(b.status())
            fw = base.get("firmware") or cache.get("firmware", {}).get(mac)
            if fw:
                base["firmware"] = fw
                if cache.get("firmware", {}).get(mac) != fw:
                    cache.setdefault("firmware", {})[mac] = fw
                    save_cache(cache)
        finally:
            b.close()
    return base


# ── CLI ────────────────────────────────────────────────────────────────────────

def run_json(args):
    try:
        if not args or args[0] == "status":
            out = session(None)
        elif args[0] == "set" and len(args) >= 3:
            out = session(lambda b: apply(b, args[1], args[2]))
        elif args[0] == "toggle":
            out = session(lambda b: toggle(b, args[1] if len(args) > 1 else None))
        else:
            raise Fail("usage: json status | json set <key> <value> | json toggle [modes]")
    except Fail as e:
        out = {"ok": False, "error": str(e)}
    except OSError as e:
        out = {"ok": False, "error": f"bluetooth error: {e.strerror or e}"}
    print(json.dumps(out))
    return 0 if out.get("ok") else 1


def fmt_batt(s):
    if not s or s.get("level") is None:
        return "?"
    return f"{s['level']}%" + ("⚡" if s.get("charging") else "")


def run_human(args):
    cmd = (args[0] if args else "status").lower()
    if cmd in ("-h", "--help", "help"):
        print(__doc__)
        return 0
    try:
        if cmd == "status" or cmd == "battery":
            st = session(None)
        elif cmd == "toggle":
            st = session(lambda b: toggle(b, args[1] if len(args) > 1 else None))
        elif cmd in ALIASES:
            st = session(lambda b: apply(b, "mode", cmd))
        else:
            print(f"Unknown command: {cmd}\n{__doc__}", file=sys.stderr)
            return 2
    except (Fail, OSError) as e:
        print(f"error: {e}", file=sys.stderr)
        return 1
    if not st.get("found"):
        print("No vivo earbuds paired.", file=sys.stderr)
        return 1
    if not st.get("connected"):
        print(f"{st['name']} is not connected.", file=sys.stderr)
        return 1
    b = st.get("battery", {})
    batt = f"left {fmt_batt(b.get('left'))}  right {fmt_batt(b.get('right'))}  case {fmt_batt(b.get('case'))}"
    if cmd == "battery":
        print(batt)
        return 0
    mode = st.get("mode", "?")
    extra = ""
    if mode == "anc" and st.get("ancLevel") in ANC_LEVELS:
        extra = f" ({ANC_LEVELS[st['ancLevel']]})"
    elif mode == "transparency" and st.get("transparency") in TRANSPARENCY:
        extra = f" ({TRANSPARENCY[st['transparency']]})"
    print(f"mode: {mode}{extra}")
    if cmd == "status":
        print(f"battery: {batt}")
    return 0


def main():
    args = sys.argv[1:]
    if args and args[0] == "json":
        sys.exit(run_json(args[1:]))
    sys.exit(run_human(args))


if __name__ == "__main__":
    main()

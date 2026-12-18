// The pairing page: Pair a device (local/LAN only; remote internet tunnelling was removed) and
// the display sleep setting. `issued` is the last attempt handed out; each request and timer
// carries its attempt, and a stale one changes nothing. `step` changes the state and returns the
// effects.

const machine = {};

// Seconds.
machine.TUNNEL_RETRIES = 3;
machine.TUNNEL_RETRY_DELAY = 1;
machine.TUNNEL_TIMEOUT = 10;
machine.CODE_TIMEOUT = 15;
machine.SCREEN_TIMEOUT = 15;

// The wait before read retry `failures`: 1, 2, then 4 seconds.
machine.readDelay = function (failures) {
    return Math.min(2 ** Math.min(failures, 5), 30);
};

machine.create = function (server, address) {
    return {
        issued: 0,
        server,
        address: typeof address === "string" && address.length > 0 ? address : null,
        screen: { status: "pending" },
        dialog: { status: "closed" },
    };
};

function nextAttempt(s) {
    s.issued += 1;
    return s.issued;
}

function attemptOf(d) {
    if (d.status === "tunnel" || d.status === "code") {
        return d.attempt;
    } else if (d.status === "ready") {
        return d.refreshing ?? null;
    }
    return null;
}

function abortDialog(s, out) {
    const a = attemptOf(s.dialog);
    if (a != null) {
        out.push({ type: "abort", attempt: a });
    }
}

function toDialog(s, out, d) {
    const cur = s.dialog;
    if (
        cur.status === d.status &&
        (cur.status === "closed" || cur.status === "unavailable" || cur.status === "turning-on" || cur.status === "failed")
    ) {
        return out;
    }
    abortDialog(s, out);
    s.dialog = d;
    return out;
}

function startTunnel(s, out) {
    abortDialog(s, out);
    const attempt = nextAttempt(s);
    s.dialog = { status: "tunnel", attempt, waiting: false, retries: 0 };
    out.push({ type: "poll-tunnel", attempt, timeout: machine.TUNNEL_TIMEOUT });
    return out;
}

function fetchAddressCode(s, out, address) {
    abortDialog(s, out);
    const attempt = nextAttempt(s);
    s.dialog = { status: "code", attempt, address };
    out.push({ type: "fetch-code", attempt, timeout: machine.CODE_TIMEOUT });
    return out;
}

// Opens the pairing flow for the server's local/LAN address or a user-entered address.
function setUp(s, out) {
    if (!s.server) {
        return toDialog(s, out, { status: "unavailable" });
    }
    if (s.address != null) {
        return fetchAddressCode(s, out, s.address);
    }
    return startTunnel(s, out);
}

function settle(s, out) {
    const d = s.dialog;
    if (d.status === "closed") {
        return out;
    }
    if (!s.server) {
        return toDialog(s, out, { status: "unavailable" });
    }
    return out;
}

function remaining(s, now) {
    const d = s.dialog;
    if (d.status !== "ready") {
        return 0;
    }
    return Math.max(0, d.expiresIn - Math.floor(Math.max(0, now - d.loadedAt) / 1000));
}
machine.remaining = remaining;

function refresh(s) {
    const attempt = nextAttempt(s);
    s.dialog.refreshing = attempt;
    return [{ type: "fetch-code", attempt, timeout: machine.CODE_TIMEOUT }];
}

function currentCode(s, attempt) {
    const d = s.dialog;
    if (d.status === "code") {
        return d.attempt === attempt;
    } else if (d.status === "ready") {
        return d.refreshing === attempt;
    }
    return false;
}

function addressOf(s) {
    return s.dialog.address || s.address || "";
}

function readDone(s, attempt, enabled) {
    const set = s.screen;
    if (set.status !== "loading" || set.waiting || set.attempt !== attempt) {
        return [];
    }
    const out = [{ type: "abort", attempt }];
    if (enabled != null) {
        s.screen = { status: "ready", enabled };
    } else if (set.failures >= 3) {
        s.screen = { status: "failed" };
    } else {
        const a = nextAttempt(s);
        s.screen = { status: "loading", attempt: a, waiting: true, failures: set.failures + 1 };
        out.push({ type: "wait", kind: "screen", attempt: a, delay: machine.readDelay(set.failures) });
    }
    return out;
}

function readScreen(s, failures, out) {
    const a = nextAttempt(s);
    s.screen = { status: "loading", attempt: a, waiting: false, failures };
    out.push({ type: "read-screen", attempt: a, timeout: machine.SCREEN_TIMEOUT });
    return out;
}

machine.step = function (s, e) {
    const t = e.type;
    const d = s.dialog;
    if (t === "main.changed") {
        const out = [];
        if (s.screen.status === "loading" || s.screen.status === "changing") {
            out.push({ type: "abort", attempt: s.screen.attempt });
        }
        if (e.active) {
            readScreen(s, 0, out);
        } else {
            s.screen = { status: e.pending ? "pending" : "inactive" };
        }
        return settle(s, out);
    } else if (t === "server.changed") {
        if (s.server === e.available) {
            return [];
        }
        s.server = e.available;
        return settle(s, []);
    } else if (t === "screen.read.done") {
        return readDone(s, e.attempt, e.enabled);
    } else if (t === "wait.ended" && e.kind === "screen") {
        const set = s.screen;
        if (set.status !== "loading" || !set.waiting || set.attempt !== e.attempt) {
            return [];
        }
        return readScreen(s, set.failures, [{ type: "abort", attempt: e.attempt }]);
    } else if (t === "screen.retry") {
        if (s.screen.status !== "failed") {
            return [];
        }
        return readScreen(s, 0, []);
    } else if (t === "screen.toggled") {
        const c = s.screen;
        let previous = null;
        if (c.status === "ready") {
            if (c.enabled === e.enabled) {
                return [];
            }
            previous = c.enabled;
        } else if (c.status === "failed") {
            previous = c.previous ?? null;
        } else {
            return [];
        }
        const a = nextAttempt(s);
        s.screen = { status: "changing", attempt: a, enabled: e.enabled, restart: false, previous };
        return [{ type: "set-screen", attempt: a, enabled: e.enabled, timeout: machine.SCREEN_TIMEOUT }];
    } else if (t === "screen.change.done") {
        const c = s.screen;
        if (c.status !== "changing" || c.attempt !== e.attempt) {
            return [];
        }
        s.screen = e.ok ? { status: "ready", enabled: c.enabled } : { status: "failed", previous: c.previous };
        return [{ type: "abort", attempt: e.attempt }];
    } else if (t === "dialog.opened") {
        if (d.status !== "closed") {
            return [];
        }
        s.dialog = { status: "turning-on" };
        const out = [{ type: "open-dialog" }];
        return setUp(s, out);
    } else if (t === "dialog.closed") {
        return toDialog(s, [], { status: "closed" });
    } else if (t === "address.saved") {
        if (d.status === "closed") {
            return [];
        }
        const next = typeof e.address === "string" && e.address.length > 0 ? e.address : null;
        const out = [];
        out.push({ type: "store-address", address: next });
        s.address = next;
        s.dialog = { status: "turning-on" };
        return setUp(s, out);
    } else if (t === "retry") {
        if (d.status !== "failed") {
            return [];
        }
        s.dialog = { status: "turning-on" };
        return setUp(s, []);
    } else if (t === "tunnel.found") {
        if (d.status !== "tunnel" || d.waiting || d.attempt !== e.attempt) {
            return [];
        }
        const a = nextAttempt(s);
        s.dialog = { status: "code", attempt: a, address: e.tunnel };
        return [
            { type: "abort", attempt: e.attempt },
            { type: "fetch-code", attempt: a, timeout: machine.CODE_TIMEOUT },
        ];
    } else if (t === "tunnel.missing") {
        if (d.status !== "tunnel" || d.waiting || d.attempt !== e.attempt) {
            return [];
        }
        if (d.retries >= machine.TUNNEL_RETRIES) {
            s.dialog = { status: "failed" };
            return [{ type: "abort", attempt: e.attempt }];
        }
        const a = nextAttempt(s);
        s.dialog = { status: "tunnel", attempt: a, waiting: true, retries: d.retries + 1 };
        return [
            { type: "abort", attempt: e.attempt },
            { type: "wait", kind: "tunnel", attempt: a, delay: machine.TUNNEL_RETRY_DELAY },
        ];
    } else if (t === "wait.ended") {
        if (d.status !== "tunnel" || !d.waiting || d.attempt !== e.attempt) {
            return [];
        }
        const a = nextAttempt(s);
        s.dialog = { status: "tunnel", attempt: a, waiting: false, retries: d.retries };
        return [
            { type: "abort", attempt: e.attempt },
            { type: "poll-tunnel", attempt: a, timeout: machine.TUNNEL_TIMEOUT },
        ];
    } else if (t === "code.loaded" || t === "code.failed") {
        if (!currentCode(s, e.attempt)) {
            return [];
        }
        const address = addressOf(s);
        if (t === "code.failed") {
            s.dialog = { status: "code-error", address };
        } else {
            const base = address.replace(/\/+$/, "");
            s.dialog = {
                status: "ready",
                address,
                code: e.code,
                url: `${base}/auth/connect/${e.code}`,
                expiresIn: e.expiresIn,
                loadedAt: e.now,
                refreshing: null,
            };
        }
        return [{ type: "abort", attempt: e.attempt }];
    } else if (t === "code.refresh") {
        if (d.status === "code-error") {
            const a = nextAttempt(s);
            s.dialog = { status: "code", attempt: a, address: d.address };
            return [{ type: "fetch-code", attempt: a, timeout: machine.CODE_TIMEOUT }];
        } else if (d.status === "ready" && d.refreshing == null) {
            return refresh(s);
        }
        return [];
    } else if (t === "tick") {
        if (d.status === "ready" && d.refreshing == null && remaining(s, e.now) === 0) {
            return refresh(s);
        }
        return [];
    }
    return [];
};

machine.page = function (s) {
    const c = s.screen;
    function checked(set) {
        return (
            ((set.status === "changing" || set.status === "ready") && set.enabled) ||
            (set.status === "failed" && set.previous === true)
        );
    }
    const mainActive = c.status !== "pending" && c.status !== "inactive";
    return {
        mainActive,
        pairDisabled: !mainActive || !s.server,
        screenChecked: checked(c),
        screenDisabled: c.status !== "ready" && c.status !== "failed",
        screenError: c.status === "failed",
        unavailable: c.status === "inactive" || !s.server,
    };
};

module.exports = machine;

// The Pairing plugin's app half: exposes Keep screen active through the `pairing` contract.
// Remote internet tunnelling was removed from GitHub Copilot Code; pairing uses the local server
// and local network addresses only.

const plugin = require("@opencode/plugin");

const RESULTS_KEPT = 64;

module.exports = plugin.defineApp((ctx) => {
    const Store = ctx.GetService("Store");
    const Contracts = ctx.GetService("Contracts");
    const Console = ctx.GetService("Console");
    const Power = ctx.GetService("Power");

    const stored = Store.Value("keepScreenActive", false);
    let lock = null;
    const results = {};
    const order = [];
    let calls = 0;
    let provided = null;

    function publish() {
        provided = Contracts.Provide("pairing", {
            screenActive: lock != null,
            results,
            request: (kind, payload) => request(kind, payload),
        });
    }

    function finish(call, value, err) {
        const key = String(call);
        results[key] = { value, error: err };
        order.push(key);
        while (order.length > RESULTS_KEPT) {
            const oldest = order.shift();
            if (oldest != null) {
                delete results[oldest];
            }
        }
    }

    function hold(enabled) {
        if (!enabled) {
            if (lock) {
                lock.Release();
                lock = null;
            }
            return true;
        }
        if (lock) {
            return true;
        }
        try {
            lock = Power.KeepAwake("Keep screen active");
            return true;
        } catch (err) {
            Console.Error(`[pairing] keep screen active failed: ${err}`);
            return false;
        }
    }

    function request(kind, payload) {
        calls += 1;
        const call = calls;
        if (kind === "setScreen") {
            const enabled = payload.enabled === true;
            if (hold(enabled)) {
                stored.Set(enabled);
                finish(call, enabled, null);
            } else {
                finish(call, null, "Keep screen active failed");
            }
            publish();
        } else {
            finish(call, null, "Remote access is not supported; use local or LAN pairing");
            publish();
        }
        return call;
    }

    const saved = stored.Get();
    if (saved === true || saved === "true") {
        hold(true);
    }
    publish();

    ctx.Disposing.Connect(() => {
        hold(false);
        if (provided) {
            provided.Withdraw();
        }
    });
});

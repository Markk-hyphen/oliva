# Sourced by Oliva's identity tests (a project path): a compose config (JSON on stdin) without what scaffolding B2
# added to the gateway on purpose: the six OLIVA_GATEWAY_* variables and dev's bind of gateway/slots. Anything
# else that differs from an older Oliva still differs. `--drop-x` also drops the top-level x- fields (anchors).
import json, sys
d = json.load(sys.stdin)
if "--drop-x" in sys.argv:
    d = {k: v for k, v in d.items() if not k.startswith("x-")}
g = d.get("services", {}).get("gateway")
if g:
    env = g.get("environment") or {}
    for k in [k for k in env if k.startswith("OLIVA_GATEWAY_")]:
        del env[k]
    if "volumes" in g:
        g["volumes"] = [v for v in g["volumes"] if not (isinstance(v, dict) and v.get("target") == "/etc/caddy/slots")]
print(json.dumps(d, sort_keys=True, indent=1))

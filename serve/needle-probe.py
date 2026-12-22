#!/usr/bin/env python3
"""needle-probe.py — one /completion probe against a local llama-server.

Reads the shared context file plus a per-depth question file, POSTs
{prompt: ctx+q, n_predict, temperature: 0, top_k: 1} to /completion,
writes the answer text to --out and the response metadata (minus content)
plus wall time to --meta as JSON. Exit 0 on success, 1 on any error.

Deployed on the board as /root/msr1/needle/probe.py (repo: serve/needle-probe.py).
"""
import argparse
import json
import sys
import time
import urllib.error
import urllib.request


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--port', required=True)
    ap.add_argument('--ctx', required=True)
    ap.add_argument('--q', required=True)
    ap.add_argument('--out', required=True)
    ap.add_argument('--meta', required=True)
    ap.add_argument('--max-tokens', type=int, default=48)
    ap.add_argument('--timeout', type=int, default=900)
    a = ap.parse_args()

    with open(a.ctx, encoding='utf-8') as f:
        ctx = f.read()
    with open(a.q, encoding='utf-8') as f:
        q = f.read()

    body = {
        'prompt': ctx + q,
        'n_predict': a.max_tokens,
        'temperature': 0,
        'top_k': 1,
    }
    req = urllib.request.Request(
        'http://127.0.0.1:%s/completion' % a.port,
        data=json.dumps(body).encode('utf-8'),
        headers={'Content-Type': 'application/json'},
    )

    t0 = time.time()
    try:
        with urllib.request.urlopen(req, timeout=a.timeout) as r:
            resp = json.loads(r.read().decode('utf-8'))
    except urllib.error.HTTPError as e:
        body = ''
        try:
            body = e.read().decode('utf-8', 'replace')[:500]
        except Exception:
            pass
        print('PROBE-ERROR: HTTP %s %s | %s' % (e.code, e.reason, body),
              file=sys.stderr)
        return 1
    except Exception as e:  # timeouts, refused — all fatal here
        print('PROBE-ERROR: %r' % (e,), file=sys.stderr)
        return 1
    wall = time.time() - t0

    content = resp.get('content', '')
    with open(a.out, 'w', encoding='utf-8') as f:
        f.write(content)
    meta = {k: v for k, v in resp.items() if k != 'content'}
    meta['wall_s'] = round(wall, 1)
    with open(a.meta, 'w', encoding='utf-8') as f:
        json.dump(meta, f, indent=1, sort_keys=True)
    print(content)
    return 0


if __name__ == '__main__':
    sys.exit(main())
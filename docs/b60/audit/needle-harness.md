# B60 needle harness (R9: ~/needle.py) — captured 22:12 EST for READ-ONLY analysis
# (full source except trivial tail; bug analysis at bottom)

import json,urllib.request,time,random,re,subprocess,sys
CORP = ''.join(open('/home/yonneh/p_'+x+'.txt').read() for x in ('prose','math','code'))
def restart_wait():
    subprocess.run(['sudo','systemctl','restart','llama-qwen4'],check=True)
    for _ in range(120):
        try:
            if json.load(urllib.request.urlopen('http://localhost:8081/health',timeout=4)).get('status')=='ok': return
        except Exception: pass
        time.sleep(2)
    raise RuntimeError('no health')
def perf():
    o=subprocess.run(['journalctl','-u','llama-qwen4','--no-pager','-n','40'],capture_output=True,text=True).stdout
    lines=[l for l in o.splitlines() if '[perf]' in l]
    return lines[-1] if lines else ''
def run(target,frac):
    code=f'ZQX-{random.randint(1000,9999)}'
    needle=f'The secret token for this test is {code}. '
    tgt_chars=int(target*3.6)
    off=random.randrange(len(CORP)//2)
    hay=(CORP[off:]+CORP[:off])*(tgt_chars//len(CORP)+2)
    hay=hay[:(tgt_chars)//len(hay)+1]          # NOTE: dead line, overwritten below
    hay=(CORP[off:]+CORP[:off]) * (tgt_chars//len(CORP)+1)
    pos=int(len(hay)*frac)
    pos=hay.rfind(' ',0,pos)
    prompt=hay[:pos]+needle+hay[pos:]+'\n\nQuestion: What is the secret token for this test? Answer with the token only.'
    # body: chat completion, single user message, temperature 0, max_tokens 24
    body=json.dumps({'messages':[{'role':'user','content':prompt}],'temperature':0,'max_tokens':24}).encode()
    # ... POST to localhost:8081 ...
    got=r['choices'][0]['message']['content'].strip()
    # verdict = OK if code in got, WRONG if got non-empty else MISS
    # row printed: target|tok=|frac=|prefill=|decode=|wall=|CAT=|verdict|ans=got[:40]
# loop depths (32768,.10)(65536,.25)(131072,.50)(196608,.75)(262144,.90)(307200,.50), restart cold between; prints NEEDLE_DONE

# ---- LEAD BUG ANALYSIS (22:12) ----
# decode t/s > 0 at every depth (tokens WERE generated) yet content=="" at EVERY depth incl 32K.
# Most probable: server routes the model's output into the reasoning channel (thinking parser auto)
# and/or answer lands in message.reasoning_content; with max_tokens=24 the whole budget goes to
# think tokens -> content empty -> MISS. Confirm via manual probe after NEEDLE_DONE:
# curl :8081 with the same 32K request and dump FULL raw JSON (every field of message),
# and/or add "thinking":{"type":"disabled"} if supported. Harness fix candidates:
#   (a) parse reasoning_content too, (b) disable thinking, (c) raise max_tokens to 64.
# NOT a model long-context verdict issue at this stage.

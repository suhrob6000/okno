#!/usr/bin/python3 -I
"""Имитация qemu-system-aarch64 для проверки Okno без Windows: экран по VNC, QMP и агент."""
import json, os, re, socket, struct, sys, threading, time
args = '\n'.join(sys.argv)
vnc = re.search(r'-vnc\nunix:(\S+)', args)[1]
qmp = re.search(r'-qmp\nunix:([^,]+)', args)[1]
home = os.path.dirname(re.search(r'file=([^\n]*?/efi-vars\.fd)', args)[1])
token = json.load(open(home + '/config.json'))['token']
P = struct.pack
size = [1024, 640]
wins = [[60, 50, 420, 280], [560, 160, 380, 300]]
log = lambda *a: print(*a, flush=True)

def frame():
    w, h = size
    rows = []
    for y in range(h):
        row = bytearray(b'\x80\x20\xa0\xff' * w)          # «обои»: в Coherence их быть не должно
        for (x, wy, ww, wh), c in zip(wins, (b'\xf5\xf5\xf5\xff', b'\x30\xc0\xf0\xff')):
            if wy <= y < wy + wh:
                row[x*4:(x+ww)*4] = (b'\xc0\x70\x20\xff' if y < wy + 32 else c) * ww
        rows.append(bytes(row))
    return b''.join(rows)

def serve_vnc():
    s = socket.socket(socket.AF_UNIX); s.bind(vnc); s.listen(1)
    c, _ = s.accept(); f = c.makefile('rb')
    c.sendall(b'RFB 003.008\n'); f.read(12); c.sendall(b'\1\1'); f.read(1); c.sendall(P('>I', 0)); f.read(1)
    c.sendall(P('>HH', *size) + bytes(16) + P('>I', 1) + b'x')
    while True:
        t = f.read(1)
        if not t: return
        t = t[0]
        if t == 0: f.read(19)
        elif t == 2: f.read(1); f.read(4 * struct.unpack('>H', f.read(2))[0])
        elif t == 3:
            inc = f.read(9)[0]
            if not inc: c.sendall(b'\0\0' + P('>H', 1) + P('>HHHHi', 0, 0, *size, 0) + frame())
        elif t == 5:
            b, x, y = struct.unpack('>BHH', f.read(5))
            if b: log('mouse', b, x, y)
        elif t == 255: f.read(1); d, _, k = struct.unpack('>HII', f.read(10)); log('key', d, hex(k))
        elif t == 251:
            f.read(1); size[:] = struct.unpack('>HH', f.read(4)); n = f.read(2)[0]; f.read(16 * n); log('size', size)
            c.sendall(b'\0\0' + P('>H', 1) + P('>HHHHi', 1, 0, *size, -308) + b'\1\0\0\0' + bytes(16))

def serve_qmp():
    s = socket.socket(socket.AF_UNIX); s.bind(qmp); s.listen(4)
    while True:
        c, _ = s.accept(); f = c.makefile('rw')
        f.write('{"QMP":{}}\n'); f.flush()
        for line in f:
            cmd = json.loads(line)['execute']; f.write('{"return":{}}\n'); f.flush()
            if cmd in ('quit', 'system_powerdown'): time.sleep(.1); os._exit(0)

def agent():
    time.sleep(2)
    c = socket.create_connection(('127.0.0.1', 47811)); f = c.makefile('r')
    send = lambda o: c.sendall((json.dumps(o) + '\n').encode())
    send({'t': 'hello', 'token': token, 'gpu': True})
    send({'t': 'apps', 'list': [['Блокнот', 'C:\\n.lnk'], ['Проводник', 'C:\\e.lnk'], ['Edge', 'C:\\m.lnk']]})
    for line in f:
        m = json.loads(line); log('agent', line.strip()[:200])
        if m['t'] == 'coherence' and m['on']:
            time.sleep(1.5); send({'t': 'windows', 'w': size[0], 'h': size[1], 'list': wins})
        if m['t'] == 'resize' :
            time.sleep(.2); send({'t': 'windows', 'w': size[0], 'h': size[1], 'list': wins})

for t in serve_vnc, serve_qmp, agent: threading.Thread(target=t, daemon=True).start()
while True: time.sleep(1)

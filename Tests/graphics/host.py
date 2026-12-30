# Пока в Windows идёт speed.ps1, считает на Mac процессорное время, видеопамять и задержку показа по этапам.
# host.py <папка serve.py> <файл OKNO_PACE> <часть пути программы, например Okno.app>
import subprocess,time,sys,os,re
D,PACE,APP=os.path.abspath(sys.argv[1]),sys.argv[2],sys.argv[3]; M=D+'/mark.txt'
def cpu():
    r={'qemu':0,'render':0,'okno':0}; ws=0
    for l in subprocess.run(['ps','-axo','time=,rss=,command='],capture_output=True,text=True).stdout.splitlines():
        if APP not in l: continue
        t,rss,c=l.split(None,2); s=0
        for p in t.split(':'): s=s*60+float(p.replace(',','.'))
        k='render' if '/render-server' in c else 'qemu' if 'bin/qemu ' in c else 'okno' if 'MacOS/Okno' in c else None
        if k: r[k]+=s
    return r
def gpu():
    t=subprocess.run(['ioreg','-r','-c','IOAccelerator','-d','1'],capture_output=True,text=True).stdout
    return [int((re.search(k+r'"=(\d+)',t) or [0,0])[1]) for k in ('In use system memory','Device Utilization %')]
def pace(a,b):
    try: L=[l.split() for l in open(PACE)]
    except OSError: return 'pace -'
    L=[l for l in L if a+2<=float(l[0])<=b]
    if not L: return 'pace -'
    m=lambda i:sum(float(l[i].rstrip(',')) for l in L)/len(L)
    return f"came {m(2):.0f} shown {m(4):.0f} fps wait {m(8):.1f} p95 {m(10):.1f} ms part {m(13):.2f} copy {m(15):.2f} ms"
def mark():
    try: return open(M).read()
    except: return ''
end=time.time()+200; now=''; out=[]; u=[]
while time.time()<end and now!='end':
    m=mark()
    if m!=now:
        if now in('idle','sparse','move','sync','free'):
            c=cpu(); d=time.time()-t0; out.append(f"{now}: Mac cpu % qemu {100*(c['qemu']-c0['qemu'])/d:.0f} render {100*(c['render']-c0['render'])/d:.0f} okno {100*(c['okno']-c0['okno'])/d:.0f} | gpu mem {g[0]>>20} MB util {sum(u)/max(1,len(u)):.0f}% | {pace(t0,time.time())}")
        now=m; c0=cpu(); t0=time.time(); u=[]; g=gpu()
    g=gpu(); u.append(g[1]); time.sleep(.5)
print('\n'.join(out))

# Вместо PyYAML для сборки render-server. Ровно то подмножество YAML, которым написан u_format.yaml.
class SafeLoader: pass
import re
def _s(v):
    v=v.strip()
    if v.startswith('['): return [_s(x) for x in v[1:-1].split(',') if x.strip()]
    if v.startswith('{'): return {k.strip():_s(x) for k,x in (p.split(':',1) for p in v[1:-1].split(','))}
    if re.fullmatch(r'-?\d+',v): return int(v)
    if v in('true','True'): return True
    if v in('false','False'): return False
    if v and v[0] in '\'"': return v[1:-1]
    return v
def load(stream,Loader=None):
    out=[];cur=None;sub=None
    for n,l in enumerate(stream.read().split('\n')):
        l=re.sub(r'(^|\s)#.*','',l).rstrip()
        if not l: continue
        ind=len(l)-len(l.lstrip())
        if l.startswith('- '): cur={};out.append(cur);sub=None;l=l[2:];ind=2;l='  '+l
        k,_,v=l.strip().partition(':')
        assert _, (n,l)
        if ind==2:
            if v.strip()=='': sub={};cur[k]=sub
            else: cur[k]=_s(v);sub=None
        elif ind==4 and sub is not None: sub[k]=_s(v)
        else: raise Exception((n,l))
    return out

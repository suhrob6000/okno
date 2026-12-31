# Готовит заголовки WDDM для 32-битного Venus из открытого libdxg (Microsoft, MIT): убирает то, что нужно только Linux.
# headers.py <include/dxg из libdxg> <куда>
import re, sys, os, shutil
source, out = sys.argv[1:]
os.makedirs(out, exist_ok=True)
for name in ('d3dkmdt.h', 'd3dkmthk.h', 'd3dukmdt.h'):
    text = open(os.path.join(source, name), encoding='utf-8', newline='').read().replace('\r', '')
    text = re.sub(r'(#include [<"])dxg/', r'\1', text)
    if name == 'd3dkmdt.h':
        text, a = re.subn(r'#define NTSTATUS .*\n', '', text)
        text, b = re.subn(r'#define STATUS_SUCCESS.*?(?=#pragma region Desktop Family)', '', text, count=1, flags=re.S)
        if (a, b) != (1, 1): sys.exit('libdxg изменился: ' + name)
    open(os.path.join(out, name), 'w', encoding='utf-8').write(text)
here = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'ddi')
for name in os.listdir(here): shutil.copy(os.path.join(here, name), out)

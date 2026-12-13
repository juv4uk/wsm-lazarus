# Звірка sensdizasm з objdump: межі інструкцій і текст (Intel) на ELF-корпусі до першого `.byte`/(bad).
# Використання: SENSDIZASM=... [OBJDUMP=...] python3 disasm-vs-objdump.py файл.elf...
import subprocess,sys,re,glob,collections
import os
OD=os.environ.get('OBJDUMP','objdump'); DZ=os.environ['SENSDIZASM']
def norm(t):
    t=t.split('#')[0]; t=re.sub(r'\s*<.*?>','',t); t=re.sub(r'\s+',' ',t.strip()); return t
def od(path):
    out=subprocess.run([OD,'-D','-b','binary','-m','i386:x86-64','-M','intel','--start-address=120',path],capture_output=True,text=True).stdout
    res=[];cur=None
    for line in out.splitlines():
        m=re.match(r'\s+([0-9a-f]+):\t([0-9a-f ]+?)\s*(?:\t(.*))?$',line)
        if not m: continue
        if m.group(3) is None: continue
        res.append((int(m.group(1),16),norm(m.group(3))))
    return res
def dz(path):
    out=subprocess.run([DZ,path],capture_output=True,text=True,encoding='utf8').stdout
    res=[]
    for line in out.splitlines():
        m=re.match(r'([0-9a-f]+):\s{2}((?:[0-9a-f]{2} )+)\s*(.*)$',line)
        if not m: continue
        a=int(m.group(1),16); a = a-0x400000 if a>=0x400000 else a
        res.append((a,norm(m.group(3))))
    return res
tot=ok=0;bad=collections.Counter();files=0;ex={}
for p in sys.argv[1:]:
    A=od(p);B=dz(p);files+=1
    da=dict(A)
    for off,t in B:
        if t.startswith('.byte'): break
        if off not in da: break
        tot+=1
        if da[off].startswith('(bad)') : break
        if da[off]==t: ok+=1
        else:
            k=(da[off].split()[0] if da[off] else '?'); bad[k]+=1; ex.setdefault(k,(off,da[off],t))
print('DISASM-OBJDUMP files=%d instr=%d match=%d'%(files,tot,ok))
for k,v in bad.most_common(12): print(k,v,ex[k])

sys.exit(0 if (tot>=500 and ok==tot) else 1)

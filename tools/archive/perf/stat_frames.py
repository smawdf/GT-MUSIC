
import re,sys
p=sys.argv[1]
segs=[];cur=[]
for line in open(p,encoding='utf-8',errors='ignore'):
    m=re.search(r'I/flutter[^:]*: (.*)$',line)
    if not m: continue
    msg=m.group(1).strip()
    if msg.startswith('PROBE evt'):
        if cur: segs.append(cur); cur=[]
        segs.append(msg); continue
    m2=re.match(r'PROBE f (\d+) (\d+) (\d+)',msg)
    if m2: cur.append((int(m2.group(1)),int(m2.group(2))/1000,int(m2.group(3))/1000))
if cur: segs.append(cur)
for s in segs:
    if isinstance(s,str): print(s); continue
    t0=s[0][0]
    n=len(s)
    ras=sorted(x[2] for x in s)
    print('  n=%d duration=%.0fms raster p50=%.2f p90=%.2f max=%.2f >8.3=%d >16.6=%d'%(
        n,(s[-1][0]-t0)/1000,ras[n//2],ras[int(n*0.9)],ras[-1],
        len([x for x in ras if x>8.3]),len([x for x in ras if x>16.6])))
    for x in s:
        if x[2]>16.6:
            print('     +%6.0fms raster=%.1f build=%.1f'%((x[0]-t0)/1000,x[2],x[1]))

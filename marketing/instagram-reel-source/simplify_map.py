import json,sys,math
src,out=sys.argv[1],sys.argv[2]
g=json.load(open(src))
PX=lambda lng,lat:((lng+73.95)*84.2,(40.73-lat)*111)
def dp(pts,eps):
    if len(pts)<3:return pts
    a,b=pts[0],pts[-1];dx,dy=b[0]-a[0],b[1]-a[1];L=math.hypot(dx,dy) or 1e-9
    i,dm=0,0
    for k in range(1,len(pts)-1):
        d=abs(dy*pts[k][0]-dx*pts[k][1]+b[0]*a[1]-b[1]*a[0])/L
        if d>dm:i,dm=k,d
    if dm>eps:return dp(pts[:i+1],eps)[:-1]+dp(pts[i:],eps)
    return [a,b]
def area(p):return abs(sum(p[i][0]*p[i-1][1]-p[i-1][0]*p[i][1] for i in range(len(p))))/2
res={}
for f in g['features']:
    name=f['properties']['BoroName'];geom=f['geometry']
    polys=geom['coordinates'] if geom['type']=='MultiPolygon' else [geom['coordinates']]
    d=[]
    for poly in polys:
        ring=[PX(*c[:2]) for c in poly[0]]
        if area(ring)<0.15:continue
        far=max(range(len(ring)),key=lambda k:math.hypot(ring[k][0]-ring[0][0],ring[k][1]-ring[0][1]))
        s=dp(ring[:far+1],0.04)[:-1]+dp(ring[far:],0.04)
        if len(s)<4:continue
        d.append('M'+'L'.join(f'{x:.2f},{y:.2f}' for x,y in s)+'Z')
    res[name]=''.join(d)
json.dump(res,open(out,'w'))
print({k:len(v) for k,v in res.items()})

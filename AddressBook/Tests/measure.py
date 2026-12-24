"""Read Core Graphics PDF fills in page order. All expected distances are in mm."""
import math
import re
import sys
import zlib
from pathlib import Path

def extrema(p, a, b, q):
    # Endpoints and extrema of one cubic coordinate.
    yield p
    yield q
    A, B, C = q-3*b+3*a-p, 2*(b-2*a+p), a-p
    if abs(A) < 1e-10:
        roots = [-C/B] if abs(B) > 1e-10 else []
    elif B*B >= 4*A*C:
        roots = [(-B+s*math.sqrt(B*B-4*A*C))/(2*A) for s in (-1,1)]
    else:
        roots = []
    for t in roots:
        if 0 < t < 1:
            u = 1-t
            yield p*u**3+3*a*t*u*u+3*b*t*t*u+q*t**3

def fills(stream):
    x, y, args = [], [], []
    for op in stream.decode('ascii').split():
        if op in ('m','l'):
            px,py = args
            x.append(px)
            y.append(py)
        elif op == 'c':
            a,b,c,d,e,f = args
            x.extend(extrema(px,a,c,e))
            y.extend(extrema(py,b,d,f))
            px,py = e,f
        elif op == 're':
            a,b,w,h = args
            x.extend((a,a+w))
            y.extend((b,b+h))
        elif op == 'f':
            k = 25.4/72
            yield ((min(x)+max(x))*k/2,148-(min(y)+max(y))*k/2,
                   (max(x)-min(x))*k,(max(y)-min(y))*k)
            x,y = [],[]
        elif op not in ('q','Q','cs','sc','h') and not op.startswith('/'):
            args.append(float(op))
            continue
        args = []

def verify(ok,label):
    if not ok:
        raise ValueError(label)
    print('PASS',label)

def read_pages(pdf):
    pages = []
    for raw in re.findall(rb'stream\r?\n(.*?)endstream', Path(pdf).read_bytes(), re.S):
        try:
            data = zlib.decompress(raw)
        except zlib.error:
            continue
        if b' m ' in data and b' f ' in data:
            pages.append(list(fills(data)))
    return pages

pages = read_pages(sys.argv[1])
verify(len(pages)==10,'住所検証PDF 10ページ')
def address(n):
    return [g for g in pages[n-1] if g[0]>68 and g[1]>30]

def near(a,b):
    return abs(a-b) < .01

for i,boxes in enumerate(pages,1):
    print('page',i,'x,y,width,height (mm)')
    for j,box in enumerate(boxes):
        print(j+1,*('%.5f'%v for v in box))

g = address(1)
verify(len(g)==35 and all(68.5<=x-w/2 and x+w/2<=90.5 and 32<=y-h/2 and y+h/2<=138
                            for x,y,w,h in g) and near(g[0][0]-g[21][0],7) and
       near(g[3][1]-g[0][1],15) and 72<g[24][0]<76 and 46<g[24][1]<52,
       '24字住所＋11字建物の3列、字送り・専用領域')
for n,step,counts,indents in [(2,5,[21,3,18],[0,0,3]),(3,3.5,[30,30,30,27],[0,0,0,3]),
                              (10,5,[1,18,2],[0,3,0])]:
    g = address(n)
    expected = [(87.5-col*(step+2),32+(row+indent+.5)*step)
                for col,(count,indent) in enumerate(zip(counts,indents)) for row in range(count)]
    verify(len(g)==len(expected) and all(near(a,x) and near(b,y) for (a,b,*_), (x,y) in zip(g,expected)),
           f'page {n} 列中心・送り{step}・建物3字下げ・続き列字下げなし')
for n in range(4,7):
    g = address(n)
    verify(len(g)==23 and near(g[19][0],87.5) and near(g[20][0],80.5) and near(g[20][1],34.5)
           and 77<g[21][0]<84 and g[20][1]<g[21][1]<g[22][1],f'page {n} 句読点・閉じ括弧の行頭回避')
g=address(7)
verify(len(g)==22 and near(g[19][0],87.5) and 77<g[20][0]<84 and g[20][1]<g[21][1]
       and near(g[21][1],39.5),'開き括弧の行末回避')
g=address(8)
verify(len(g)==24 and g[18][0]>85 and all(near(x,80.5) and near(y,34.5+i*5)
        for i,(x,y,*_) in enumerate(g[19:])),'12-34を次列に維持')
g=[g for g in pages[8] if 10<g[0]<32 and 72<g[1]<120]
verify(len(g)==8 and all(near(g[i][1]-g[i-1][1],3.6) for i in (1,2,4,5))
       and all(near(g[i][0],g[i//3*3][0]) for i in range(6))
       and g[0][0]-g[0][2]/2-g[3][0]-g[3][2]/2>=1.499 and g[3][0]>g[6][0],
       '差出人の住所・建物は独立列、送り3.6mm・列間1.5mm以上')

if len(sys.argv) > 2:
    sender_pages = read_pages(sys.argv[2])
    verify(len(sender_pages) == 3, '差出人検証PDF 3ページ')
    all_aligned = True
    for number, (boxes, address_count, name_count) in enumerate(
        zip(sender_pages, (6, 6, 48), (6, 4, 6)), 1
    ):
        text = [(x, y, w, h) for x, y, w, h in boxes if 10 < x < 32 and 70 < y < 121]
        verify(len(text) == address_count + name_count, f'差出人 {number}ページ目の文字数')
        address_bottom = max(y + h / 2 for _, y, _, h in text[:address_count])
        names_bottom = max(y + h / 2 for _, y, _, h in text[address_count:])
        print(f'差出人 {number}ページ目の下端 mm 住所・建物名 {address_bottom:.5f} 氏名 {names_bottom:.5f}')
        all_aligned &= near(address_bottom, 120.14) and near(names_bottom, 120.14)
    verify(all_aligned, '短い住所の連名・個人と長い住所で領域下端120.14mmに揃う')

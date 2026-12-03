#!/usr/bin/env python3
"""Validate actual bundled fixtures and Python translations of Dart indicators.
Developer-only dependencies: numpy, pandas. Does not compile Flutter/Dart.
"""
import datetime as dt
import json, math
from pathlib import Path
import numpy as np
import pandas as pd
ROOT=Path(__file__).resolve().parents[1]
DATA=ROOT/'packages/foundation/core_data/assets/mock/trading_mock_dataset.json'
ASSETS=DATA.parent/'chart_history'
IST=dt.timezone(dt.timedelta(hours=5,minutes=30))
def time(r):return dt.datetime.fromtimestamp(r[0]*60,IST)
def day(r):return time(r).date()
def compact(c):return [int(dt.datetime.fromisoformat(c['startedAt']).timestamp())//60,*[round(c[k]*100) for k in ('open','high','low','close')],c['volume']]
def merge(rows):return [rows[0][0],rows[0][1],max(r[2] for r in rows),min(r[3] for r in rows),rows[-1][4],sum(r[5] for r in rows)]
def aggregate(rows,interval):
    result=[]
    for r in rows:
        t=time(r);bucket=r[0]-(t.hour*60+t.minute-555)%interval
        if result and result[-1][0]==bucket:
            p=result[-1];p[2]=max(p[2],r[2]);p[3]=min(p[3],r[3]);p[4]=r[4];p[5]+=r[5]
        else:result.append([bucket,*r[1:]])
    return result
# Direct recurrences matching advanced_chart.dart; pandas reference below.
def sma(x,n):
    out=[];total=0.
    for i,v in enumerate(x):
        total+=v
        if i>=n:total-=x[i-n]
        out.append(np.nan if i+1<n else total/n)
    return np.array(out)
def ema(x,n):
    seed=sma(x,n);p=None;out=[]
    for i,v in enumerate(x):
        if i+1<n:out.append(np.nan);continue
        p=seed[i] if p is None else p+(v-p)*2/(n+1);out.append(p)
    return np.array(out)
def rsi(x,n=14):
    g=l=0.;out=[np.nan]
    for i in range(1,len(x)):
        d=x[i]-x[i-1];up=max(0.,d);down=max(0.,-d)
        if i<=n:
            g+=up;l+=down
            if i<n:out.append(np.nan);continue
            g/=n;l/=n
        else:g=(g*(n-1)+up)/n;l=(l*(n-1)+down)/n
        out.append(50. if l==0 and g==0 else 100. if l==0 else 100-100/(1+g/l))
    return np.array(out)
def ref_ema(s,n,alpha=None):
    a=s.dropna();result=pd.Series(np.nan,index=s.index,dtype=float)
    if len(a)<n:return result
    seed=pd.Series([a.iloc[:n].mean(),*a.iloc[n:].tolist()],index=a.index[n-1:])
    result.loc[seed.index]=seed.ewm(alpha=2/(n+1) if alpha is None else alpha,adjust=False).mean()
    return result
def indicators(rows):
    x=np.array([r[4] for r in rows],dtype=float);s=pd.Series(x);sm=sma(x,20);em=ema(x,20);rs=rsi(x)
    u=np.full(len(x),np.nan);l=u.copy()
    for i in range(19,len(x)):
        offset=2*math.sqrt(sum((x[j]-sm[i])**2 for j in range(i-19,i+1))/20);u[i]=sm[i]+offset;l[i]=sm[i]-offset
    macd=ema(x,12)-ema(x,26);valid=macd[np.isfinite(macd)];sig=np.concatenate([np.full(len(x)-len(valid),np.nan),ema(valid,9)])
    mean=s.rolling(20).mean();std=s.rolling(20).std(ddof=0);delta=s.diff();g=ref_ema(delta.clip(lower=0),14,1/14);loss=ref_ema(-delta.clip(upper=0),14,1/14)
    rr=100-100/(1+g/loss);rr[(g==0)&(loss==0)]=50
    rm=ref_ema(s,12)-ref_ema(s,26);rsig=ref_ema(rm,9)
    actual=[sm,em,sm,u,l,rs,macd,sig,macd-sig];expected=[mean,ref_ema(s,20),mean,mean+2*std,mean-2*std,rr,rm,rsig,rm-rsig]
    for a,b in zip(actual,expected):np.testing.assert_allclose(a,b.to_numpy(),rtol=1e-9,atol=2e-5,equal_nan=True)
    assert np.all((rs[np.isfinite(rs)]>=0)&(rs[np.isfinite(rs)]<=100))
    assert np.all(u[19:]>=sm[19:]) and np.all(sm[19:]>=l[19:])
    return actual,len(x)*len(actual)
def viewport(rows,lines,start):
    assert 0<=start<len(rows) and all(np.isfinite(line[start:]).all() for line in lines)
    n=len(rows)-start
    for zoom,pan,follow in ((1,0,True),(2,0,True),(6,0,True),(2,100000,False),(6,-100000,False)):
        count=min(n,max(12,math.floor(n/zoom+.5)));ms=n-count;left=ms if follow else min(ms,max(0,math.floor(ms-pan/8+.5)));right=left+count
        for width in (240.,320.,640.):
            slot=width/count
            for i in (left,right-1):
                center=slot*(i-left+.5);assert 0<center<width
                assert left+min(count-1,max(0,math.floor(center/slot)))==i
                assert all(np.isfinite(line[start+i]) for line in lines)
            assert left+min(count-1,math.floor(width/slot))==right-1

def main():
    data=json.loads(DATA.read_text());bases={f['id']:f for f in data['funds']};keys=set();nc=nd=series=values=views=0
    holidays={dt.date.fromisoformat(d) for d in data['metadata']['history']['holidays']};through=dt.date.fromisoformat(data['metadata']['history']['completedThrough']);counts={k:[] for k in ('EQUITY','FUTURE','OPTION')}
    for record in [*data['funds'],*data['marketListings']]:
        base=bases[record.get('fundId',record.get('id'))];key=f"{base['id']}__{record['exchange']}";keys.add(key);obj=json.loads((ASSETS/(key+'.json')).read_text());d,m=obj['daily'],obj['minutes'];tick=obj['tickSizeMinor'];lot=obj['lotSize'];expiry=dt.date.fromisoformat(base['expiryDate']) if base['expiryDate'] else None;listing=dt.date.fromisoformat(obj['fictionalListingDate'])
        assert obj['version']==1 and obj['fundId']==base['id'] and obj['exchange']==record['exchange']
        assert tick==round(record['tickSize']*100) and lot==(1 if base['instrumentType']=='EQUITY' else base['lotSize'])
        for rows in (d,m):
            assert rows and all(len(r)==6 and all(type(v) is int for v in r) for r in rows)
            assert all(a[0]<b[0] for a,b in zip(rows,rows[1:]))
            assert all(0<r[3]<=min(r[1],r[4])<=max(r[1],r[4])<=r[2] and r[5]>=0 and r[5]%lot==0 and all(p%tick==0 for p in r[1:5]) for r in rows)
            assert all(listing<=day(r)<=through and day(r).weekday()<5 and day(r) not in holidays and (expiry is None or day(r)<=expiry) for r in rows)
        assert day(d[0])==listing and day(d[-1])==dt.date.fromisoformat(obj['asOf'])
        if not expiry:assert len(d)==730
        dates=[];date=listing
        while date<=day(d[-1]):
            if date.weekday()<5 and date not in holidays:dates.append(date)
            date+=dt.timedelta(days=1)
        assert [day(r) for r in d]==dates
        anchor=record['ltp'] if expiry and expiry<=through else record['previousClose'];assert abs(d[-1][4]-round(anchor*100))<=tick/2+.5
        assert [compact(c) for c in record['dailyCandles']]==d[-252:] and [compact(c) for c in record['intradayCandles']]==m[-75:]
        if 'priceHistory' in record:
            for label,k in (('oneMonth',22),('threeMonths',63)):assert record['priceHistory'][label]==[{'date':day(r).isoformat(),'value':r[4]/100} for r in d[-k:]]
        assert len(m)==16*375 and len(d)>=16
        for i,dc in enumerate(d[-16:]):
            rows=m[i*375:(i+1)*375];assert time(rows[0]).time()==dt.time(9,15) and time(rows[-1]).time()==dt.time(15,29)
            assert all(b[0]==a[0]+1 and b[1]==a[4] for a,b in zip(rows,rows[1:]));assert merge(rows)==dc
        counts[base['instrumentType']].append(len(d));nd+=len(d);nc+=len(m)
        lines,k=indicators(d);series+=1;values+=k
        for lookback in (5,21,63,126,252,1000000):viewport(d,lines,max(33,len(d)-lookback));views+=1
        for interval in (1,5,15,30,60):
            rows=aggregate(m,interval);per=math.ceil(375/interval);assert len(rows)==16*per
            for i,dc in enumerate(d[-16:]):assert merge(rows[i*per:(i+1)*per])==dc
            lines,k=indicators(rows);series+=1;values+=k;start=len(rows)-per;viewport(rows,lines,start);views+=1
            # Verify causal warm-up even when only the first market-open bar is visible.
            viewport(rows[:start+1],[line[:start+1] for line in lines],start)
        if key=='TCS_EQ__NSE':print('TCS NSE:',len(d),'raw daily bars;',len(d)-33,'chartable; last completed',day(d[-1]),'close',d[-1][4]/100)
    assert keys=={p.stem for p in ASSETS.glob('*.json')}
    print(f'PASS: {len(keys)} instrument/exchange histories, {len(bases)} instruments.')
    print(f'PASS: {nd:,} daily + {nc:,} minute OHLCV bars: chronological order, calendar, expiry, tick and lot alignment, and catalogue consistency.')
    print(f'PASS: {len(keys)*16:,} daily sessions reconciled exactly against minute bars and five aggregated intervals.')
    print(f'PASS: {series} full indicator series; {values:,} component slots compared with independent pandas reference (including warm-up nulls).')
    print(f'PASS: {views} period/interval views + {len(keys)*5} market-open views; complete visible indicators, zoom/pan/edge hit testing.')
    print('Daily candle counts:',{k:(min(v),max(v)) for k,v in counts.items()})
    print('Fixture and reference-model validation passed. Flutter/Dart runtime not exercised.')
if __name__=='__main__':main()

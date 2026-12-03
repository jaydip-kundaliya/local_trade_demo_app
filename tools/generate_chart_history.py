#!/usr/bin/env python3
"""Generate deterministic, fictional chart history. No market data is fetched.
Run from project root: python tools/generate_chart_history.py --as-of 2026-12-02
The date is the last completed mock trading day; optional --holiday YYYY-MM-DD.
Existing valid daily OHLC anchors are retained when regenerating the same fixture.
"""
import argparse
import datetime as dt
import hashlib
import json
import math
import random
from pathlib import Path

IST = dt.timezone(dt.timedelta(hours=5, minutes=30))
UTC = dt.timezone.utc
DAY = dt.timedelta(days=1)
MINUTE = dt.timedelta(minutes=1)
ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / 'packages/foundation/core_data/assets/mock/trading_mock_dataset.json'
HISTORY = DATA.parent / 'chart_history'
SESSIONS = 16
EQUITY_DAYS = 730  # >2 years plus an extended indicator warm-up

def session(day):
    return dt.datetime.combine(day, dt.time(9, 15), IST)

def rng_for(key):
    return random.Random(int.from_bytes(hashlib.sha256(key.encode()).digest()[:8], 'big'))

def day_of(candle):
    return dt.datetime.fromisoformat(candle['startedAt']).astimezone(IST).date()

def units(price, tick):
    return max(1, round(float(price) * 100 / tick))

def price(value, tick):
    return round(value * tick / 100, 2)

def calendar(end, expiry, holidays):
    if expiry:
        start = expiry - dt.timedelta(days=365)  # fictional listing assumption, not an exchange fact
        return [start + dt.timedelta(days=i) for i in range((end-start).days+1)
                if (start+dt.timedelta(days=i)).weekday()<5 and start+dt.timedelta(days=i) not in holidays]
    result=[]
    while len(result)<EQUITY_DAYS:
        if end.weekday()<5 and end not in holidays: result.append(end)
        end-=DAY
    return result[::-1]

def build_daily(record, base, end, holidays, key):
    tick=round(record['tickSize']*100)
    lot=max(1,int(base['lotSize'])) if base['instrumentType']!='EQUITY' else 1
    expiry=dt.date.fromisoformat(base['expiryDate']) if base.get('expiryDate') else None
    end=min(end,expiry) if expiry else end
    dates=calendar(end,expiry,holidays)
    if not dates: raise ValueError(f'No history for {key}')
    # Existing 2026 fixture anchors, not previous generated history. This makes
    # regenerating the same snapshot reproducible and avoids accumulating drift.
    original={day_of(c):c for c in record['dailyCandles'] if not c.get('syntheticHistory')}
    anchors={i:units(original[d]['close'],tick) for i,d in enumerate(dates) if d in original}
    anchors[len(dates)-1]=units(record['ltp'] if expiry and expiry<=end else record['previousClose'],tick)
    keys=sorted(anchors)
    closes=[0]*len(dates)
    for i,p in anchors.items(): closes[i]=p
    randomizer=rng_for(key+':daily')
    vol=.012 if base['instrumentType']=='EQUITY' else .018 if base['instrumentType']=='FUTURE' else .035
    for i in range(keys[0]-1,-1,-1):
        closes[i]=max(1,round(closes[i+1]*math.exp(randomizer.uniform(-vol,vol))))
    for a,b in zip(keys,keys[1:]):
        noise=0.0
        for i in range(a+1,b):
            frac=(i-a)/(b-a)
            noise=max(-.10,min(.10,noise+randomizer.uniform(-vol,vol)))
            target=math.log(closes[a])*(1-frac)+math.log(closes[b])*frac
            closes[i]=max(1,round(math.exp(target+noise*math.sin(math.pi*frac))))
    result=[]
    base_lots=max(1,round(record['volume']/lot))
    for i,(day,close) in enumerate(zip(dates,closes)):
        # Draw on every row, even when preserving OHLC anchors, for deterministic regeneration.
        previous=closes[i-1] if i else close
        op=max(1,round(previous*math.exp(randomizer.uniform(-vol/3,vol/3))))
        high=max(op,close)+max(1,round(max(op,close)*randomizer.uniform(.001,vol)))
        low=max(1,min(op,close)-max(1,round(min(op,close)*randomizer.uniform(.001,vol))))
        if day in original and i!=len(dates)-1:
            old=original[day]
            op=units(old['open'],tick); high=max(op,close,units(old['high'],tick)); low=min(op,close,units(old['low'],tick))
        quantity=max(1,round(base_lots*randomizer.uniform(.55,1.45)))*lot
        row={'startedAt':session(day).isoformat(),'open':price(op,tick),'high':price(high,tick),'low':price(low,tick),'close':price(close,tick),'volume':quantity,'syntheticHistory':day not in original or i==len(dates)-1}
        result.append(row)
    return result,tick,lot,expiry,dates[0]

def minute_rows(daily,tick,lot,key):
    """375 one-minute bars whose aggregate reproduces the exact daily OHLCV."""
    day=day_of(daily); r=rng_for(key+':'+day.isoformat()); start=session(day)
    op,hi,lo,cl=(units(daily[k],tick) for k in ('open','high','low','close'))
    first,second=r.randint(40,150),r.randint(210,330)
    if r.choice([True,False]): a,b=hi,lo
    else:a,b=lo,hi
    anchors=[(0,op),(first,a),(second,b),(374,cl)]
    closes=[0]*375
    for i,v in anchors: closes[i]=v
    for (a_i,a_p),(b_i,b_p) in zip(anchors,anchors[1:]):
        length=b_i-a_i
        walk=[0.0]
        momentum=0.0
        for j in range(1,length+1):
            if j%r.randint(9,24)==0: momentum=r.uniform(-.55,.55)
            volatility=(hi-lo)*(.015 if (a_i+j)<30 or (a_i+j)>345 else .009)
            walk.append(walk[-1]+r.gauss(momentum,max(.3,volatility)))
        for j in range(1,length):
            f=j/length
            bridge=walk[j]-f*walk[-1]
            closes[a_i+j]=min(hi,max(lo,round(a_p+(b_p-a_p)*f+bridge)))
    # Allocate integer lots exactly, including illiquid derivatives with zero-volume minutes.
    total=daily['volume']//lot
    weights=[r.randint(1,5)+(2 if i<30 or i>=345 else 0) for i in range(375)]
    weight_total=sum(weights)
    cumulative=0; allocated=0; rows=[]
    for i,c in enumerate(closes):
        o=op if i==0 else closes[i-1]
        h=min(hi,max(o,c)+r.randint(0,max(1,round((hi-lo)*.015))))
        l=max(lo,min(o,c)-r.randint(0,max(1,round((hi-lo)*.015))))
        cumulative+=weights[i]; next_allocated=total*cumulative//weight_total
        q=(next_allocated-allocated)*lot; allocated=next_allocated
        rows.append([int((start+i*MINUTE).timestamp())//60,o*tick,h*tick,l*tick,c*tick,q])
    return rows

def json_candle(row):
    timestamp,o,h,l,c,v=row
    return {'startedAt':dt.datetime.fromtimestamp(timestamp*60,IST).isoformat(),'open':o/100,'high':h/100,'low':l/100,'close':c/100,'volume':v}

def generate(as_of,holidays):
    data=json.loads(DATA.read_text()); HISTORY.mkdir(exist_ok=True)
    bases={f['id']:f for f in data['funds']}
    for record in [*data['funds'],*data['marketListings']]:
        base=bases[record.get('fundId',record.get('id'))]; key=f"{base['id']}__{record['exchange']}"
        daily,tick,lot,expiry,listing=build_daily(record,base,as_of,holidays,key)
        minutes=[row for d in daily[-SESSIONS:] for row in minute_rows(d,tick,lot,key)]
        # Recent catalogue views remain lightweight; the full history is loaded lazily.
        record['dailyCandles']=daily[-252:]
        record['intradayCandles']=[json_candle(row) for row in minutes[-75:]]
        if 'priceHistory' in record:
            record['priceHistory']={label:[{'date':day_of(c).isoformat(),'value':c['close']} for c in daily[-n:]] for label,n in [('oneMonth',22),('threeMonths',63)]}
        # Compact integer arrays keep the chart warm-up history out of the startup catalogue.
        payload={'version':1,'fundId':base['id'],'exchange':record['exchange'],'fictionalListingDate':listing.isoformat(),'expiryDate':base.get('expiryDate'),'asOf':day_of(daily[-1]).isoformat(),'tickSizeMinor':tick,'lotSize':lot,'daily':[[int(session(day_of(c)).timestamp())//60,*[units(c[k],tick)*tick for k in ('open','high','low','close')],c['volume']] for c in daily],'minutes':minutes}
        (HISTORY/(key+'.json')).write_text(json.dumps(payload,separators=(',',':'))+'\n')
    data['metadata']['history']={'simulated':True,'completedThrough':as_of.isoformat(),'daily':'730 weekday candles for equities; derivatives limited to fictional 365-calendar-day listing window ending no later than expiry; recent 252 candles in catalogue; full data in chart_history assets','intraday':'16 completed sessions per listing; 375 one-minute OHLCV candles per session; latest 75 minutes in catalogue, full warm-up in chart_history assets','oneMonth':'Last 22 daily closing observations','threeMonths':'Last 63 daily closing observations','holidays':sorted(d.isoformat() for d in holidays),'warmup':'33 or more preceding observations reserved where available for complete indicators; All means chartable history'}
    DATA.write_text(json.dumps(data,separators=(',',':'))+'\n')
    print(f'Generated {len(data["funds"])+len(data["marketListings"])} instrument/exchange histories.')

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--as-of',type=dt.date.fromisoformat,required=True)
    parser.add_argument('--holiday',type=dt.date.fromisoformat,action='append',default=[])
    args=parser.parse_args(); generate(args.as_of,set(args.holiday))

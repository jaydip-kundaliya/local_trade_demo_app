"""Exercise production chart-cache SQL with Python SQLite, not Flutter."""
from pathlib import Path
import sqlite3, re
source = (Path(__file__).resolve().parents[1] / 'lib/src/trading/api/observed_chart_history.dart').read_text()
schema = re.search(r'CREATE TABLE observed_bars .*?\)"""', source, re.S).group()[:-3]
upsert = re.search(r'INSERT INTO observed_bars.*?"""', source, re.S).group()[:-3]
db = sqlite3.connect(':memory:')
db.execute(schema)
def add(key, interval, start, stamp, price, volume):
    db.execute(upsert, (key,interval,start,stamp,price,price,price,price,volume))
add('A:NSE',1,0,100,100,5)
add('A:NSE',1,0,200,110,7)
add('A:NSE',1,0,200,110,7)
add('A:NSE',1,0,150,999,20)
add('A:NSE',1,0,300,90,3)
assert db.execute('SELECT open_minor,high_minor,low_minor,close_minor,volume FROM observed_bars').fetchone() == (100,110,90,90,15)
add('A:BSE',1,0,100,50,2)
add('A:NSE',1440,0,100,100,5)
assert db.execute('SELECT count(*) FROM observed_bars').fetchone()[0] == 3
db.commit()
db.execute('BEGIN')
add('A:NSE',1,60000,60100,200,1)
db.rollback()
assert db.execute('SELECT count(*) FROM observed_bars').fetchone()[0] == 3
assert db.execute('PRAGMA integrity_check').fetchone()[0] == 'ok'
print('Observed chart history SQL: deduplication, stale writes, OHLCV, market/interval isolation and rollback passed')

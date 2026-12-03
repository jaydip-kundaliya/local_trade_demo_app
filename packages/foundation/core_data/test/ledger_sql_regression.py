import sqlite3,re,ast
from pathlib import Path
# Run with Python 3; tests SQL extracted from Dart, not Flutter integration.
s=(Path(__file__).resolve().parents[1] / 'lib/src/orderbook/api/orderbook_local_api_impl.dart').read_text(encoding='utf-8')
# more direct pattern for literals
pat=r'''"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*' '''.rstrip()
def join(src): return ''.join(ast.literal_eval(x.group()) for x in re.finditer(pat,src))
db=sqlite3.connect(':memory:')
for name in ['Journal','Movements','DepositEvents','TypedEvents','ReleaseEvents']:
    src=s.split(f'static Future<void> _create{name}(DatabaseExecutor db) async {{',1)[1].split('\n  }',1)[0]
    for m in re.finditer(r'await db\.execute\((.*?)\);[ 	]*$',src,re.S|re.M): db.execute(join(m.group(1)))
# verify actual reconciliation queries from Dart
queries=[]
for name in ['mismatches','walletMismatches']:
    expr=s.split(f'final {name} = await txn.rawQuery(',1)[1].split(', [checkpoint]);',1)[0]
    queries.append(join(expr))
def journal(i,kind,settled,reserved,ds,dr):
    db.execute('INSERT INTO financial_journal VALUES (?,?,?,?,?,?,?,?)',(i,kind,'2026-12-03T00:00:00Z','{}','{}',settled,reserved,settled-reserved))
    db.execute('INSERT INTO financial_movements VALUES (?,?,?,?,?,?)',(i,kind,'2026-12-03T00:00:00Z',ds,dr,ds-dr))
journal(1,'opening_balance',10000,0,10000,0)
db.execute('INSERT INTO financial_replay_baseline VALUES(1,1)')
journal(2,'order_commit',10000,5000,0,5000)
def typed(id,rev,kind,amount,settled,reserved):
    db.execute('INSERT INTO financial_typed_events(event_id,journal_id,kind,source_id,amount_paise,settled_delta_paise,reserved_delta_paise,occurred_at_utc,committed_at_utc) VALUES(?,?,?,?,?,?,?,?,?)',(id,rev,kind,'o',amount,settled,reserved,'now','now'))
typed('r',2,'reservation',5000,0,5000)
journal(3,'order_commit',6000,0,-4000,-5000)
typed('b',3,'buy_fill',3990,-3990,0); typed('f',3,'brokerage',10,-10,0)
db.execute('INSERT INTO financial_release_events VALUES(?,?,?,?,?,?)',('release',3,'o',5000,'fill','now'))
journal(4,'wallet_commit',8000,0,2000,0)
db.execute('INSERT INTO financial_deposit_events VALUES(?,?,?,?,?,?)',('dep',4,'bank',2000,'now','now'))
journal(5,'wallet_commit',7000,0,-1000,0);typed('w',5,'withdrawal',1000,-1000,0)
assert all(not db.execute(q,(1,)).fetchall() for q in queries)
replay = s.split('static Future<(int, int)> _replayBalances(DatabaseExecutor txn) async {',1)[1].split('\n  }',1)[0]
replay_queries = [join(m.group(1)) for m in re.finditer(r'txn\.rawQuery\((.*?), \[checkpoint\]\)', replay, re.S)]
assert len(replay_queries) == 4
assert [db.execute(q,(1,)).fetchone() for q in replay_queries] == [(-5000,5000),(2000,),(5000,),(0,)]
# The typed event reserve sum is 5000; release cancels the entire hold.
assert 10000 - 5000 + 2000 == 7000
assert 5000 - 5000 == 0
assert db.execute('SELECT SUM(settled_delta_paise), SUM(reserved_delta_paise),SUM(available_delta_paise) FROM financial_movements').fetchone()==(7000,0,7000)
db.commit()
for sql,args in [('UPDATE financial_release_events SET amount_paise=1',()),('DELETE FROM financial_release_events',()),('INSERT INTO financial_release_events VALUES(?,?,?,?,?,?)',('release',3,'o',5000,'fill','now')),('INSERT INTO financial_release_events VALUES(?,?,?,?,?,?)',('bad',999,'o',1,'cancel','now')),('INSERT INTO financial_release_events VALUES(?,?,?,?,?,?)',('bad',3,'o',0,'cancel','now')),('UPDATE financial_replay_baseline SET journal_id=2',())]:
    try: db.execute(sql,args); raise AssertionError(sql)
    except sqlite3.IntegrityError: db.rollback()
try:
    with db:
        journal(6,'order_commit',7000,100,0,100)
        assert db.execute(queries[0],(1,)).fetchall()==[(6,)]
        raise RuntimeError('rollback on mismatch')
except RuntimeError: pass
assert db.execute('SELECT COUNT(*) FROM financial_journal').fetchone()==(5,)
print('PASS: actual extracted schema; releases, deposit/withdrawal reconciliation, movement replay, immutable records, duplicate/missing/zero rejection, rollback on mismatch')

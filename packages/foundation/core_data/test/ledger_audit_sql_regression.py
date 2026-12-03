"""Test actual history and reservation SQL from the Dart implementation."""
import runpy
from pathlib import Path
ctx = runpy.run_path(str(Path(__file__).with_name('ledger_sql_regression.py')))
db, s, join = ctx['db'], ctx['s'], ctx['join']
q = join(s.split('final events = await txn.rawQuery(\n',1)[1].split('[cursor, end, cursor, end, cursor, end, cursor, end]',1)[0])
rows = db.execute(q, [1, 5]*4).fetchall()
assert len(rows) == 6, rows
assert sum(r[12] for r in rows) == -3000
assert sum(r[13] for r in rows) == 0
assert len(db.execute(q,[1,2]*4).fetchall()) == 1
assert len(db.execute(q,[2,3]*4).fetchall()) == 3
assert len(db.execute(q,[3,5]*4).fetchall()) == 2
# Existing fixture reserves without an order_id; create an independent pair.
q2 = join(s.split('final changes = await txn.rawQuery(',1)[1].split(', [checkpoint, checkpoint]);',1)[0])
ctx['journal'](6,'order_commit',7000,100,0,100)
db.execute("INSERT INTO financial_typed_events(event_id,journal_id,kind,source_id,order_id,amount_paise,settled_delta_paise,reserved_delta_paise,occurred_at_utc,committed_at_utc) VALUES('hold6',6,'reservation','a','a',100,0,100,'now','now')")
assert db.execute(q2,(5,5)).fetchall()==[('a',100)]
ctx['journal'](7,'order_commit',7000,0,0,-100)
db.execute("INSERT INTO financial_release_events VALUES('release7',7,'b',100,'cancel','now')")
# Aggregate zero is insufficient; grouped replay exposes the wrong-order release.
assert db.execute(q2,(5,5)).fetchall()==[('a',100),('b',-100)]
assert db.execute('PRAGMA integrity_check').fetchall()==[('ok',)]
print('PASS: unified history SQL, revision boundaries, signed cash/hold deltas, wrong-order release detection inputs, integrity_check')

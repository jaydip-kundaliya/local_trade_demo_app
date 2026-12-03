"""SQLite v11 DDL regression; does not execute Dart valuation logic."""
import ast
import re
import sqlite3
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / 'lib/src/orderbook/api/orderbook_local_api_impl.dart').read_text()
body = source.split('static Future<void> _createNavSnapshots(DatabaseExecutor db) async {',1)[1].split('\n  }',1)[0]
statements = [ast.literal_eval(m) for m in re.findall(r'await db\.execute\((.+)\);',body)]
assert len(statements) == 4
with sqlite3.connect(':memory:') as db:
    db.execute('CREATE TABLE financial_journal (id INTEGER PRIMARY KEY)')
    db.execute('INSERT INTO financial_journal VALUES (1)')
    db.execute('PRAGMA user_version=10')
    db.commit()
    try:
        with db:
            db.execute('BEGIN IMMEDIATE')
            for sql in statements: db.execute(sql)
            db.execute('PRAGMA user_version=11')
            raise RuntimeError('simulate migration failure')
    except RuntimeError:
        pass
    assert db.execute('PRAGMA user_version').fetchone() == (10,)
    assert not db.execute("SELECT name FROM sqlite_master WHERE name='portfolio_nav_snapshots'").fetchall()
    with db:
        db.execute('BEGIN IMMEDIATE')
        for sql in statements: db.execute(sql)
        db.execute('PRAGMA user_version=11')
    insert='INSERT INTO portfolio_nav_snapshots VALUES (?,?,?,?,?)'
    with db:
        db.execute(insert,('2026-12-02','now',1,150000,'{}'))
        db.execute(insert,('2026-12-03','now',1,None,'{}'))
    for sql,args in [(insert,('2026-12-02','now',1,0,'{}')),(insert,('2026-12-04','now',99,0,'{}')),('UPDATE portfolio_nav_snapshots SET equity_paise=0',()),('DELETE FROM portfolio_nav_snapshots',())]:
        try:
            with db: db.execute(sql,args)
        except sqlite3.IntegrityError: pass
        else: raise AssertionError(sql)
    assert db.execute('SELECT equity_paise FROM portfolio_nav_snapshots ORDER BY session_date').fetchall()==[(150000,),(None,)]
    assert db.execute('PRAGMA integrity_check').fetchone()==('ok',)
    assert db.execute('PRAGMA user_version').fetchone()==(11,)
print('PASS: v11 NAV migration rollback, missing valuation, immutable rows, journal references and integrity')

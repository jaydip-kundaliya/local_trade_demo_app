"""Exercise extracted v10 wallet receipt DDL, not Dart integration."""
import ast
import re
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / 'lib/src/orderbook/api/orderbook_local_api_impl.dart').read_text()

def schema(db, method):
    body = source.split(f'static Future<void> {method}(DatabaseExecutor db) async {{', 1)[1].split('\n  }', 1)[0]
    for sql in re.findall(r'await db\.execute\((.*?)\);[ \t]*$', body, re.S | re.M):
        db.execute(''.join(ast.literal_eval(x.group()) for x in re.finditer(r'''"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*' ''', sql+' ', re.X)))

with tempfile.TemporaryDirectory() as tmp:
    path = str(Path(tmp) / 'wallet.db')
    db = sqlite3.connect(path)
    schema(db, '_createJournal')
    schema(db, '_createRequestRegistry')
    db.execute("INSERT INTO financial_order_requests VALUES ('order_a','original','now')")
    db.execute('CREATE TABLE wallet_snapshot (id INTEGER PRIMARY KEY, payload TEXT)')
    db.execute("INSERT INTO wallet_snapshot VALUES (1,'before')")
    db.execute("INSERT INTO financial_journal VALUES (1,'migration_baseline','now','{}','{}',0,0,0)")
    db.execute('PRAGMA user_version=9')
    db.commit()
    with db:
        db.execute('BEGIN IMMEDIATE')
        schema(db, '_createWalletRequests')
        schema(db, '_createOrderMutationRequests')
        db.execute('PRAGMA user_version=10')
    assert db.execute('SELECT fingerprint FROM financial_order_requests').fetchone() == ('original',)
    insert = 'INSERT INTO financial_wallet_requests VALUES (?,?,?,?,?,?)'
    receipt = ('deposit','same',10000,'bank','now',1)
    with db:
        db.execute(insert,receipt)
        db.execute(insert,('withdrawal','same',2000,'bank','now',1))
        db.execute("UPDATE wallet_snapshot SET payload='reset'")
    db.close()
    db = sqlite3.connect(path)
    assert db.execute('PRAGMA user_version').fetchone() == (10,)
    assert db.execute("SELECT amount_paise FROM financial_wallet_requests WHERE kind='deposit' AND request_id='same'").fetchone() == (10000,)
    for sql,args in [(insert,receipt),(insert,('deposit','same',11000,'bank','now',1)),(insert,('deposit','bad',100,'bank','now',99)),(insert,('deposit','zero',0,'bank','now',1)),('DELETE FROM financial_wallet_requests',()),('UPDATE financial_wallet_requests SET amount_paise=1',())]:
        try:
            with db:
                db.execute("UPDATE wallet_snapshot SET payload='invalid'")
                db.execute(sql,args)
        except sqlite3.IntegrityError:
            pass
        else:
            raise AssertionError((sql,args))
        assert db.execute('SELECT payload FROM wallet_snapshot').fetchone() == ('reset',)
    child = '''import sqlite3,sys,os
c=sqlite3.connect(sys.argv[1]);c.execute('BEGIN IMMEDIATE')
c.execute("INSERT INTO financial_wallet_requests VALUES ('deposit','interrupted',500,'bank','now',1)")
c.execute("UPDATE wallet_snapshot SET payload='interrupted'")
os._exit(23)
'''
    assert subprocess.run([sys.executable,'-c',child,path]).returncode == 23
    db.close(); db = sqlite3.connect(path)
    assert db.execute("SELECT COUNT(*) FROM financial_wallet_requests WHERE request_id='interrupted'").fetchone() == (0,)
    assert db.execute('SELECT payload FROM wallet_snapshot').fetchone() == ('reset',)
    # Order receipt and journal must commit together, and remain immutable.
    with db:
        db.execute("INSERT INTO financial_journal VALUES (2,'order_commit','now','{}','{\"orders\":[]}',0,0,0)")
        db.execute("INSERT INTO financial_order_mutation_requests VALUES ('modify_a','original',1,2)")
    for sql in ["INSERT INTO financial_order_mutation_requests VALUES ('modify_a','different',1,2)",
                "INSERT INTO financial_order_mutation_requests VALUES ('modify_b','original',1,1)",
                "UPDATE financial_order_mutation_requests SET fingerprint='different'",
                "DELETE FROM financial_order_mutation_requests"]:
        try:
            with db:
                db.execute(sql)
        except sqlite3.IntegrityError:
            pass
        else:
            raise AssertionError(sql)
    db.close(); db = sqlite3.connect(path)
    assert db.execute("SELECT fingerprint,changed_count,journal_id FROM financial_order_mutation_requests WHERE request_id='modify_a'").fetchone() == ('original',1,2)
    # The receipt's immutable journal revision is independent of the current wallet.
    with db:
        db.execute("INSERT INTO financial_journal VALUES (3,'wallet_commit','now','[]','{\"availableBalance\":100,\"deposits\":[]}',10000,0,10000)")
        db.execute(insert,('deposit','snapshot',10000,'bank','now',3))
        db.execute("INSERT INTO financial_journal VALUES (4,'wallet_commit','later','[]','{\"availableBalance\":0,\"deposits\":[]}',0,0,0)")
    row = db.execute("SELECT j.id,j.available_paise FROM financial_wallet_requests r JOIN financial_journal j ON j.id=r.journal_id WHERE r.kind='deposit' AND r.request_id='snapshot'").fetchone()
    assert row == (3,10000)
    assert db.execute('SELECT available_paise FROM financial_journal ORDER BY id DESC LIMIT 1').fetchone() == (0,)
    assert db.execute('PRAGMA integrity_check').fetchone() == ('ok',)
    db.close()
print('PASS: v10 wallet and order receipt SQL, v9 registry preservation, reset/restart persistence, duplicate and immutable receipt constraints, rollback after interruption')

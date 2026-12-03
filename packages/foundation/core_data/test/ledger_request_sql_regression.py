"""Test actual registry SQL and interrupted SQLite writes, not Dart integration."""
import ast
import re
import sqlite3
import subprocess
import sys
import tempfile
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / 'lib/src/orderbook/api/orderbook_local_api_impl.dart').read_text(encoding='utf-8')
body = source.split('static Future<void> _createRequestRegistry(DatabaseExecutor db) async {', 1)[1].split('\n  }', 1)[0]
pattern = r'''"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*' '''.rstrip()
with tempfile.TemporaryDirectory() as directory:
    path = str(Path(directory) / 'test.db')
    db = sqlite3.connect(path)
    db.execute('PRAGMA synchronous=FULL')
    for match in re.finditer(r'await db\.execute\((.*?)\);[ \t]*$', body, re.S | re.M):
        db.execute(''.join(ast.literal_eval(x.group()) for x in re.finditer(pattern, match.group(1))))
    db.execute('CREATE TABLE test_order_snapshot (id INTEGER PRIMARY KEY, payload TEXT)')
    db.execute("INSERT INTO test_order_snapshot VALUES(1,'original')")
    db.execute('PRAGMA user_version=8')
    db.commit()
    # Simulate a killed process with an uncommitted registry entry and snapshot.
    child = '''import sqlite3,sys,os
c=sqlite3.connect(sys.argv[1]); c.execute('BEGIN IMMEDIATE')
c.execute("INSERT INTO financial_order_requests VALUES('order_a','payload_a','now')")
c.execute("UPDATE test_order_snapshot SET payload='changed'")
c.execute('PRAGMA user_version=9'); os._exit(23)
'''
    assert subprocess.run([sys.executable, '-c', child, path]).returncode == 23
    db.close(); db = sqlite3.connect(path)
    assert db.execute('PRAGMA quick_check').fetchone() == ('ok',)
    assert db.execute('PRAGMA user_version').fetchone() == (8,)
    assert db.execute('SELECT * FROM financial_order_requests').fetchall() == []
    assert db.execute('SELECT payload FROM test_order_snapshot').fetchone() == ('original',)
    with db:
        db.execute("INSERT INTO financial_order_requests VALUES('order_a','payload_a','now')")
        db.execute("UPDATE test_order_snapshot SET payload='committed'")
        db.execute('PRAGMA user_version=9')
    db.close(); db = sqlite3.connect(path)
    assert db.execute('SELECT fingerprint FROM financial_order_requests').fetchone() == ('payload_a',)
    for sql in ("INSERT INTO financial_order_requests VALUES('order_a','payload_a','now')",
                "INSERT INTO financial_order_requests VALUES('order_a','different','now')",
                "INSERT INTO financial_order_requests VALUES('order_b','','now')",
                "UPDATE financial_order_requests SET fingerprint='different'",
                "DELETE FROM financial_order_requests"):
        try:
            with db:
                db.execute("UPDATE test_order_snapshot SET payload='invalid'")
                db.execute(sql)
        except sqlite3.IntegrityError:
            pass
        else:
            raise AssertionError(sql)
        assert db.execute('SELECT payload FROM test_order_snapshot').fetchone() == ('committed',)
    assert db.execute('PRAGMA user_version').fetchone() == (9,)
    db.close()
print('PASS: registry constraints, committed restart persistence, interrupted write rollback and duplicate rollback (SQLite only)')

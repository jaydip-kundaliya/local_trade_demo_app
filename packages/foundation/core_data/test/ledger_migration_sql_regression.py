"""SQLite migration primitives; not a substitute for sqflite device tests."""
import ast
import re
import sqlite3
from pathlib import Path

source = (Path(__file__).resolve().parents[1] / 'lib/src/orderbook/api/orderbook_local_api_impl.dart').read_text(encoding='utf-8')
pattern = r'''"(?:[^"\\]|\\.)*"|'(?:[^'\\]|\\.)*' '''.rstrip()

def create(db, name):
    body = source.split(f'static Future<void> _create{name}(DatabaseExecutor db) async {{', 1)[1].split('\n  }', 1)[0]
    for match in re.finditer(r'await db\.execute\((.*?)\);[ \t]*$', body, re.S | re.M):
        db.execute(''.join(ast.literal_eval(x.group()) for x in re.finditer(pattern, match.group(1))))

for old in range(8):
    db = sqlite3.connect(':memory:')
    for table in ('order_snapshot', 'wallet_snapshot'):
        db.execute(f'CREATE TABLE {table} (id INTEGER PRIMARY KEY, payload TEXT NOT NULL)')
    order = '{"orders":[]}'
    wallet = '{"availableBalance":123.45,"deposits":[]}'
    db.execute('INSERT INTO order_snapshot VALUES(1,?)', (order,))
    db.execute('INSERT INTO wallet_snapshot VALUES(1,?)', (wallet,))
    stages = [(3, 'Journal'), (4, 'Movements'), (5, 'DepositEvents'), (6, 'TypedEvents'), (7, 'ReleaseEvents')]
    for version, name in stages:
        if old >= version:
            create(db, name)
    db.execute(f'PRAGMA user_version={old}')
    db.commit()
    # Fault injection: DDL, backup and version must all roll back.
    try:
        with db:
            db.execute('BEGIN')
            for version, name in stages:
                if old < version:
                    create(db, name)
            create(db, 'MigrationBackup')
            db.execute('INSERT INTO financial_migration_backup VALUES(1,?,8,?,?,?,?,?,NULL)', (old,'now','sqlite','sqlite',order,wallet))
            db.execute('PRAGMA user_version=8')
            raise RuntimeError('simulated validation failure')
    except RuntimeError:
        pass
    assert db.execute('PRAGMA user_version').fetchone() == (old,)
    assert not db.execute("SELECT name FROM sqlite_master WHERE name='financial_migration_backup'").fetchall()
    for version, name in stages:
        table = {'Journal':'financial_journal','Movements':'financial_movements','DepositEvents':'financial_deposit_events','TypedEvents':'financial_typed_events','ReleaseEvents':'financial_release_events'}[name]
        assert bool(db.execute('SELECT name FROM sqlite_master WHERE name=?',(table,)).fetchall()) == (old >= version)
    assert db.execute('SELECT payload FROM order_snapshot').fetchone() == (order,)
    assert db.execute('SELECT payload FROM wallet_snapshot').fetchone() == (wallet,)
    with db:
        db.execute('BEGIN')
        for version, name in stages:
            if old < version:
                create(db, name)
        create(db, 'MigrationBackup')
        db.execute('INSERT INTO financial_migration_backup VALUES(1,?,8,?,?,?,?,?,NULL)', (old,'now','sqlite','sqlite',order,wallet))
        db.execute('PRAGMA user_version=8')
    assert db.execute('SELECT order_payload,wallet_payload FROM financial_migration_backup').fetchone() == (order,wallet)
    for sql in ('UPDATE financial_migration_backup SET order_payload=NULL', 'DELETE FROM financial_migration_backup'):
        try:
            with db: db.execute(sql)
        except sqlite3.IntegrityError:
            pass
        else:
            raise AssertionError(sql)
    assert db.execute('PRAGMA integrity_check').fetchone() == ('ok',)
    db.close()
print('PASS: backup schema, immutable payloads, transactional DDL/version rollback and integrity (versions 0–7, SQL primitives only)')

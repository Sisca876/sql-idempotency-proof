"""Logic model of the T-SQL contract, tested without a SQL Server instance.

Mirrors dbo.PlaceOrderIdempotent: atomic claim via UNIQUE(account, key),
replay on same key+hash, reject on same key+different hash, account scope,
and a concurrent duplicate race (exactly one winner). SQLite enforces the
same unique-constraint arbitration the article relies on in SQL Server.
This proves the contract logic; the T-SQL itself still needs a run on a
real SQL Server before the article draft ships.
"""
import hashlib
import sqlite3
import threading


def request_hash(account, amount):
    return hashlib.sha256(f"{account}:{amount}".encode()).digest()


class Mismatch(Exception):
    pass


def place_order(db_path, account, key, amount):
    con = sqlite3.connect(db_path, timeout=10)
    con.execute("PRAGMA journal_mode=WAL")
    try:
        h = request_hash(account, amount)
        try:
            with con:  # one transaction: claim + order + link
                con.execute(
                    "INSERT INTO idempotency_keys VALUES (?,?,?,NULL)",
                    (account, key, h),
                )
                cur = con.execute(
                    "INSERT INTO orders(account, amount) VALUES (?,?)",
                    (account, amount),
                )
                order_id = cur.lastrowid
                con.execute(
                    "UPDATE idempotency_keys SET order_id=? "
                    "WHERE account=? AND key=?",
                    (order_id, account, key),
                )
            return order_id, False
        except sqlite3.IntegrityError:
            row = con.execute(
                "SELECT hash, order_id FROM idempotency_keys "
                "WHERE account=? AND key=?",
                (account, key),
            ).fetchone()
            if row[0] != h:
                raise Mismatch("key reused with different request")
            return row[1], True
    finally:
        con.close()


def main():
    import os, tempfile

    path = os.path.join(tempfile.mkdtemp(), "demo.db")
    con = sqlite3.connect(path)
    con.executescript(
        """
        CREATE TABLE orders(id INTEGER PRIMARY KEY, account INT, amount INT);
        CREATE TABLE idempotency_keys(
            account INT, key TEXT, hash BLOB, order_id INT,
            UNIQUE(account, key));
        """
    )
    con.commit(); con.close()

    first, replay = place_order(path, 42, "order-abc", 5000)
    assert not replay
    again, replay = place_order(path, 42, "order-abc", 5000)
    assert replay and again == first, "retry must replay original order"

    try:
        place_order(path, 42, "order-abc", 9999)
        raise AssertionError("mismatch must be rejected")
    except Mismatch:
        pass

    other, replay = place_order(path, 7, "order-abc", 5000)
    assert not replay and other != first, "key is scoped per account"

    # Concurrent duplicates: 20 threads, same key+amount -> one order.
    results, errors = [], []
    def worker():
        try:
            results.append(place_order(path, 99, "race-key", 1000))
        except Exception as e:  # noqa: BLE001
            errors.append(e)
    threads = [threading.Thread(target=worker) for _ in range(20)]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert not errors, errors
    assert len({oid for oid, _ in results}) == 1, results
    assert sum(1 for _, r in results if not r) == 1, "exactly one winner"

    con = sqlite3.connect(path)
    total = con.execute("SELECT COUNT(*) FROM orders").fetchone()[0]
    assert total == 3, total  # account 42, account 7, race winner
    print("PASS: claim, replay, mismatch, account scope, 20-way race = 1 order")


if __name__ == "__main__":
    main()

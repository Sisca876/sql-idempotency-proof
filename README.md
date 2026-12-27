# Retry-safe stored procedures in SQL Server — demo scripts

Companion scripts for the proposed SQLShack article
"Making SQL Server Stored Procedures Safe to Retry".

| File | What it shows |
|---|---|
| `00-naive-bug-repro.sql` | Check-then-insert (`IF NOT EXISTS` … `INSERT`) duplicating an order under two concurrent sessions |
| `01-schema-and-procedure.sql` | `Orders` + `IdempotencyKeys` with `UNIQUE (AccountId, IdempotencyKey)`, and `dbo.PlaceOrderIdempotent`: atomic claim, replay on duplicate, reject on hash mismatch |
| `02-test-scenarios.sql` | First call, replay, mismatch rejection, per-account scope, final row counts |
| `model_test.py` | Executable logic model of the same contract (claim/replay/mismatch/scope/20-way race), run and passing |

Requirements: SQL Server 2016+ test database for the `.sql` files
(`THROW`, `HASHBYTES('SHA2_256', …)`, `DROP … IF EXISTS`).
Run `01` then `02`; run `00` with two query windows to see the bug first.

Status: contract logic verified by `model_test.py` (PASS). The T-SQL
scripts are written to the same contract and will be executed on a real
SQL Server instance, with results captured for the article's images,
before the draft is submitted.

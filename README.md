# Retry-safe stored procedures in SQL Server — demo scripts

[![SQL Server demo](https://github.com/Sisca876/sql-idempotency-proof/actions/workflows/sql-server.yml/badge.svg)](https://github.com/Sisca876/sql-idempotency-proof/actions/workflows/sql-server.yml)

Companion scripts for the proposed SQLShack article
"Making SQL Server Stored Procedures Safe to Retry".

| File | What it shows |
|---|---|
| `00-naive-bug-repro.sql` | Check-then-insert (`IF NOT EXISTS` … `INSERT`) duplicating an order under two concurrent sessions |
| `01-schema-and-procedure.sql` | `Orders` + `IdempotencyKeys` with `UNIQUE (AccountId, IdempotencyKey)`, and `dbo.PlaceOrderIdempotent`: atomic claim, replay on duplicate, reject on hash mismatch; `XACT_ABORT OFF` + no ROLLBACK on the duplicate path, so `INSERT...EXEC` callers don't hit Msg 3915 on replay (any ROLLBACK, even to a savepoint, raises it; the failed claim INSERT wrote nothing, so there is nothing to undo) |
| `02-test-scenarios.sql` | First call, replay, mismatch rejection, per-account scope, final row counts |
| `model_test.py` | Executable logic model of the same contract (claim/replay/mismatch/scope/20-way race), run and passing |
| `ci/03-ci-assertions.sql` | Assertions that `THROW` on any contract violation (first call, replay, mismatch `50002`, account scope, empty key `50001`, row counts) |
| `ci/race.sh` | 10 parallel sessions, same key: exactly 1 order, 1 winner, 9 replays |
| `.github/workflows/sql-server.yml` | CI: runs all of the above on a real SQL Server 2022 service container |

Requirements: SQL Server 2016+ test database for the `.sql` files
(`THROW`, `HASHBYTES('SHA2_256', …)`, `DROP … IF EXISTS`).
Run `01` then `02`; run `00` with two query windows to see the bug first.

Status: contract logic verified by `model_test.py` (PASS), and the
T-SQL itself runs in GitHub Actions against SQL Server 2022
(Developer edition service container): naive bug reproduced as
2 orders, procedure assertions, and the 10-way concurrent race
asserted to exactly 1 order. See the workflow badge above for the
latest run; results will be captured for the article's images
before the draft is submitted.

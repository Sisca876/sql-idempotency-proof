#!/usr/bin/env bash
# Concurrent-duplicate race against real SQL Server: N parallel sessions
# EXEC the same (AccountId, IdempotencyKey, Amount). Exactly one order
# may be created, every session must return that same OrderId, and
# exactly one session may report WasReplay=0.
# Expects: SQLCMDPASSWORD set, database IdempotencyDemo with
# 01-schema-and-procedure.sql already applied, and sqlcmd available
# (SQLCMD env var, default /opt/mssql-tools18/bin/sqlcmd).
# -C trusts the container's self-signed certificate (tools18 encrypts
# by default); -b makes any SQL error exit non-zero.
set -euo pipefail

N="${1:-10}"
ACCOUNT=9901
SQLCMD="${SQLCMD:-/opt/mssql-tools18/bin/sqlcmd}"

sqlcmd_q() {
  "$SQLCMD" -S localhost,1433 -U sa -C \
    -d IdempotencyDemo -b -h -1 -W -s '|' -Q "$1"
}

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

pids=()
for i in $(seq 1 "$N"); do
  sqlcmd_q "SET NOCOUNT ON; EXEC dbo.PlaceOrderIdempotent @AccountId=$ACCOUNT, @IdempotencyKey=N'ci-race', @AmountCents=1000;" \
    >"$tmp/$i.out" 2>"$tmp/$i.err" &
  pids+=($!)
done

fail=0
for pid in "${pids[@]}"; do
  wait "$pid" || fail=1
done
if [ "$fail" -ne 0 ]; then
  echo "FAIL: at least one concurrent session errored" >&2
  cat "$tmp"/*.err >&2
  exit 1
fi

# Result rows look like:  <OrderId>|<WasReplay>
rows="$(grep -hE '^[0-9]+\|[01]$' "$tmp"/*.out || true)"
echo "Concurrent results (OrderId|WasReplay):"
echo "$rows"

count="$(printf '%s\n' "$rows" | grep -c . || true)"
distinct_ids="$(printf '%s\n' "$rows" | cut -d'|' -f1 | sort -u | grep -c . || true)"
winners="$(printf '%s\n' "$rows" | grep -c '|0$' || true)"

[ "$count" -eq "$N" ]        || { echo "FAIL: expected $N results, got $count" >&2; exit 1; }
[ "$distinct_ids" -eq 1 ]    || { echo "FAIL: expected 1 distinct OrderId, got $distinct_ids" >&2; exit 1; }
[ "$winners" -eq 1 ]         || { echo "FAIL: expected exactly 1 winner (WasReplay=0), got $winners" >&2; exit 1; }

orders="$(sqlcmd_q "SET NOCOUNT ON; SELECT COUNT(*) FROM dbo.Orders WHERE AccountId=$ACCOUNT;" | tr -d ' \r')"
[ "$orders" = "1" ] || { echo "FAIL: expected exactly 1 order row, got '$orders'" >&2; exit 1; }

echo "PASS: $N-way concurrent duplicates = 1 order, 1 winner, $((N - 1)) replays"

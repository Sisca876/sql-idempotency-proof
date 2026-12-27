-- CI assertions for dbo.PlaceOrderIdempotent. Run after
-- 01-schema-and-procedure.sql with sqlcmd -b: any failed assertion
-- THROWs, sqlcmd exits non-zero, and the workflow job fails.
-- Uses its own accounts/keys so it is independent of 02-test-scenarios.sql.
SET NOCOUNT ON;

CREATE TABLE #Result (OrderId int NOT NULL, WasReplay bit NOT NULL);

-- 1) First call creates the order, WasReplay = 0.
INSERT #Result EXEC dbo.PlaceOrderIdempotent
    @AccountId = 4201, @IdempotencyKey = N'ci-order-1', @AmountCents = 5000;
DECLARE @FirstId int = (SELECT OrderId FROM #Result);
IF @FirstId IS NULL OR EXISTS (SELECT 1 FROM #Result WHERE WasReplay <> 0)
    THROW 51001, 'FAIL: first call must create order with WasReplay=0', 1;
DELETE #Result;

-- 2) Retry, same key + same amount: replays the original OrderId.
INSERT #Result EXEC dbo.PlaceOrderIdempotent
    @AccountId = 4201, @IdempotencyKey = N'ci-order-1', @AmountCents = 5000;
IF NOT EXISTS (SELECT 1 FROM #Result WHERE OrderId = @FirstId AND WasReplay = 1)
    THROW 51002, 'FAIL: retry must replay original OrderId with WasReplay=1', 1;
DELETE #Result;

-- 3) Same key, different amount: rejected with error 50002, no new order.
BEGIN TRY
    EXEC dbo.PlaceOrderIdempotent
        @AccountId = 4201, @IdempotencyKey = N'ci-order-1', @AmountCents = 9999;
    THROW 51003, 'FAIL: mismatch was not rejected', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50002 THROW;
END CATCH;

-- 3b) Regression (Msg 3915): mismatch through INSERT...EXEC must also
-- surface 50002, not "Cannot use the ROLLBACK statement within an
-- INSERT-EXEC statement". The replay in step 2 already covers the
-- duplicate-key path through INSERT...EXEC; this covers the reject path.
BEGIN TRY
    INSERT #Result EXEC dbo.PlaceOrderIdempotent
        @AccountId = 4201, @IdempotencyKey = N'ci-order-1', @AmountCents = 9999;
    THROW 51009, 'FAIL: INSERT-EXEC mismatch was not rejected', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50002 THROW;
END CATCH;
DELETE #Result;

-- 4) Same key under a different account is a different operation.
INSERT #Result EXEC dbo.PlaceOrderIdempotent
    @AccountId = 4202, @IdempotencyKey = N'ci-order-1', @AmountCents = 5000;
IF EXISTS (SELECT 1 FROM #Result WHERE OrderId = @FirstId OR WasReplay <> 0)
    THROW 51004, 'FAIL: key must be scoped per account', 1;
DELETE #Result;

-- 5) Missing key is rejected with error 50001.
BEGIN TRY
    EXEC dbo.PlaceOrderIdempotent
        @AccountId = 4201, @IdempotencyKey = N'', @AmountCents = 5000;
    THROW 51005, 'FAIL: empty key was not rejected', 1;
END TRY
BEGIN CATCH
    IF ERROR_NUMBER() <> 50001 THROW;
END CATCH;

-- 6) Final state for the CI accounts: exactly 2 orders, 2 claimed keys.
IF (SELECT COUNT(*) FROM dbo.Orders WHERE AccountId IN (4201, 4202)) <> 2
    THROW 51006, 'FAIL: expected exactly 2 orders for CI accounts', 1;
IF (SELECT COUNT(*) FROM dbo.IdempotencyKeys WHERE AccountId IN (4201, 4202)) <> 2
    THROW 51007, 'FAIL: expected exactly 2 idempotency keys for CI accounts', 1;
IF EXISTS (SELECT 1 FROM dbo.IdempotencyKeys
           WHERE AccountId IN (4201, 4202) AND OrderId IS NULL)
    THROW 51008, 'FAIL: every claimed key must link to its order', 1;

PRINT 'PASS: first call, replay, mismatch 50002, account scope, empty key 50001, counts';
GO

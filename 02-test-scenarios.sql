-- Scenarios for dbo.PlaceOrderIdempotent. Run after 01-schema-and-procedure.sql.
SET NOCOUNT ON;

PRINT '1) First call creates the order';
EXEC dbo.PlaceOrderIdempotent @AccountId = 42, @IdempotencyKey = N'order-abc', @AmountCents = 5000;

PRINT '2) Retry with same key + same amount replays, no second order';
EXEC dbo.PlaceOrderIdempotent @AccountId = 42, @IdempotencyKey = N'order-abc', @AmountCents = 5000;

PRINT '3) Same key, different amount is rejected (error 50002 expected)';
BEGIN TRY
    EXEC dbo.PlaceOrderIdempotent @AccountId = 42, @IdempotencyKey = N'order-abc', @AmountCents = 9999;
    PRINT '   UNEXPECTED: mismatch was not rejected';
END TRY
BEGIN CATCH
    PRINT '   Rejected as expected: ' + ERROR_MESSAGE();
END CATCH;

PRINT '4) Same key under a different account is a different operation';
EXEC dbo.PlaceOrderIdempotent @AccountId = 7, @IdempotencyKey = N'order-abc', @AmountCents = 5000;

PRINT '5) Final state: exactly 2 orders (one per account), not 4';
SELECT OrderId, AccountId, AmountCents FROM dbo.Orders ORDER BY OrderId;
SELECT AccountId, IdempotencyKey, OrderId FROM dbo.IdempotencyKeys ORDER BY AccountId;

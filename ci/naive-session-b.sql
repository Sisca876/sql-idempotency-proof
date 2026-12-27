-- Session B: runs while Session A is paused at WAITFOR, so the table
-- still looks empty and this check passes as well.
SET NOCOUNT ON;
IF NOT EXISTS (SELECT 1 FROM dbo.NaiveOrders
               WHERE AccountId = 42 AND IdempotencyKey = N'order-abc')
    INSERT dbo.NaiveOrders (AccountId, IdempotencyKey, AmountCents)
    VALUES (42, N'order-abc', 5000);
GO

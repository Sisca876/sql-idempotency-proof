-- Session A: passes the check, pauses, then inserts. Session B runs
-- during the pause, also passes the check, and inserts too: 2 orders.
SET NOCOUNT ON;
IF NOT EXISTS (SELECT 1 FROM dbo.NaiveOrders
               WHERE AccountId = 42 AND IdempotencyKey = N'order-abc')
BEGIN
    WAITFOR DELAY '00:00:05';
    INSERT dbo.NaiveOrders (AccountId, IdempotencyKey, AmountCents)
    VALUES (42, N'order-abc', 5000);
END;
GO

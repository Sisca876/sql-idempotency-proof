-- The bug the article opens with: check-then-insert races.
-- Run Session A block, then Session B block in a second query window
-- while A is paused at WAITFOR. Both checks pass, both insert: 2 orders
-- for one user intent. No unique constraint exists to stop them.
SET NOCOUNT ON;
GO
DROP TABLE IF EXISTS dbo.NaiveOrders;
CREATE TABLE dbo.NaiveOrders
(
    OrderId        int IDENTITY(1,1) PRIMARY KEY,
    AccountId      int NOT NULL,
    IdempotencyKey nvarchar(128) NOT NULL,
    AmountCents    int NOT NULL
);
GO

-- ===== Session A (run first) =====
IF NOT EXISTS (SELECT 1 FROM dbo.NaiveOrders
               WHERE AccountId = 42 AND IdempotencyKey = N'order-abc')
BEGIN
    WAITFOR DELAY '00:00:10';  -- window for Session B to pass its check too
    INSERT dbo.NaiveOrders (AccountId, IdempotencyKey, AmountCents)
    VALUES (42, N'order-abc', 5000);
END;
SELECT * FROM dbo.NaiveOrders;  -- expect 2 rows after both sessions finish

-- ===== Session B (run during A's WAITFOR, separate window) =====
-- IF NOT EXISTS (SELECT 1 FROM dbo.NaiveOrders
--                WHERE AccountId = 42 AND IdempotencyKey = N'order-abc')
--     INSERT dbo.NaiveOrders (AccountId, IdempotencyKey, AmountCents)
--     VALUES (42, N'order-abc', 5000);

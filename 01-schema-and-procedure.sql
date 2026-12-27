-- SQL Server demo: retry-safe order placement with an idempotency key.
-- Run in a test database. SQL Server 2016+ (uses THROW, HASHBYTES SHA2_256).
SET NOCOUNT ON;
GO

DROP PROCEDURE IF EXISTS dbo.PlaceOrderIdempotent;
DROP TABLE IF EXISTS dbo.IdempotencyKeys;
DROP TABLE IF EXISTS dbo.Orders;
GO

CREATE TABLE dbo.Orders
(
    OrderId     int IDENTITY(1,1) NOT NULL PRIMARY KEY,
    AccountId   int           NOT NULL,
    AmountCents int           NOT NULL CHECK (AmountCents > 0),
    CreatedUtc  datetime2(3)  NOT NULL DEFAULT SYSUTCDATETIME()
);

CREATE TABLE dbo.IdempotencyKeys
(
    AccountId       int           NOT NULL,
    IdempotencyKey  nvarchar(128) NOT NULL,
    RequestHash     binary(32)    NOT NULL,
    OrderId         int           NULL REFERENCES dbo.Orders(OrderId),
    CreatedUtc      datetime2(3)  NOT NULL DEFAULT SYSUTCDATETIME(),
    -- The unique constraint is the whole trick: it turns "check then insert"
    -- (which races) into one atomic claim the engine arbitrates.
    CONSTRAINT UQ_IdempotencyKeys_Account_Key
        UNIQUE (AccountId, IdempotencyKey)
);
GO

CREATE PROCEDURE dbo.PlaceOrderIdempotent
    @AccountId      int,
    @IdempotencyKey nvarchar(128),
    @AmountCents    int
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF @IdempotencyKey IS NULL OR LEN(@IdempotencyKey) = 0
        THROW 50001, 'IdempotencyKey is required.', 1;

    DECLARE @RequestHash binary(32) =
        HASHBYTES('SHA2_256', CONCAT(@AccountId, N':', @AmountCents));

    BEGIN TRY
        BEGIN TRANSACTION;

        -- Atomic claim. If a concurrent twin already claimed this key,
        -- this INSERT blocks on the unique index, then raises 2627
        -- once the winner commits (or succeeds if the winner rolled back).
        INSERT dbo.IdempotencyKeys (AccountId, IdempotencyKey, RequestHash)
        VALUES (@AccountId, @IdempotencyKey, @RequestHash);

        INSERT dbo.Orders (AccountId, AmountCents)
        VALUES (@AccountId, @AmountCents);

        DECLARE @OrderId int = CAST(SCOPE_IDENTITY() AS int);

        UPDATE dbo.IdempotencyKeys
        SET OrderId = @OrderId
        WHERE AccountId = @AccountId AND IdempotencyKey = @IdempotencyKey;

        COMMIT TRANSACTION;

        SELECT @OrderId AS OrderId, CAST(0 AS bit) AS WasReplay;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0 ROLLBACK TRANSACTION;

        -- 2627 = unique constraint violation: this key was already claimed.
        IF ERROR_NUMBER() <> 2627 THROW;

        DECLARE @StoredHash binary(32), @StoredOrderId int;
        SELECT @StoredHash = RequestHash, @StoredOrderId = OrderId
        FROM dbo.IdempotencyKeys
        WHERE AccountId = @AccountId AND IdempotencyKey = @IdempotencyKey;

        IF @StoredHash <> @RequestHash
            THROW 50002, 'IdempotencyKey reused with a different request.', 1;

        -- Same key, same request: replay the original result, charge nothing.
        SELECT @StoredOrderId AS OrderId, CAST(1 AS bit) AS WasReplay;
    END CATCH;
END;
GO

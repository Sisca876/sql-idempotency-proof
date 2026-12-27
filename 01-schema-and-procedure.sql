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
    -- Deliberately OFF, not ON: with XACT_ABORT ON, the expected 2627
    -- duplicate-key error dooms the transaction (XACT_STATE() = -1),
    -- leaving only a full ROLLBACK -- which SQL Server forbids inside
    -- INSERT...EXEC (Msg 3915, "Cannot use the ROLLBACK statement
    -- within an INSERT-EXEC statement"). Callers that capture the
    -- result with INSERT #Result EXEC ... would break on every replay.
    -- With OFF, 2627 is statement-terminating, the transaction stays
    -- committable, and the CATCH below can roll back to a savepoint.
    SET XACT_ABORT OFF;

    IF @IdempotencyKey IS NULL OR LEN(@IdempotencyKey) = 0
        THROW 50001, 'IdempotencyKey is required.', 1;

    DECLARE @RequestHash binary(32) =
        HASHBYTES('SHA2_256', CONCAT(@AccountId, N':', @AmountCents));

    BEGIN TRY
        -- Owns its transaction: call it outside an explicit caller
        -- transaction. (Inside one, BEGIN/COMMIT only move @@TRANCOUNT
        -- and the savepoint rollback still undoes just this procedure's
        -- writes, but the claim is not durable until the caller commits,
        -- which weakens the replay guarantee.)
        BEGIN TRANSACTION;
        -- Savepoint before any write: the CATCH rolls back to here
        -- (undoing only this procedure's writes) and then COMMITs the
        -- now-empty transaction. Any ROLLBACK, even to a savepoint, is illegal inside
        -- INSERT...EXEC (Msg 3915), so the duplicate path skips it.
        SAVE TRANSACTION PlaceOrderClaim;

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
        DECLARE @ErrorNumber int = ERROR_NUMBER();

        IF XACT_STATE() = 1
        BEGIN
            -- Duplicate claim (2627/2601): the failed INSERT wrote
            -- nothing, so skip ROLLBACK entirely -- any ROLLBACK raises
            -- Msg 3915 for INSERT...EXEC callers (see XACT_ABORT note).
            IF @ErrorNumber NOT IN (2627, 2601) ROLLBACK TRANSACTION PlaceOrderClaim;
            COMMIT TRANSACTION;
        END
        ELSE IF XACT_STATE() = -1
            -- Doomed transaction (e.g. a fatal error, not the expected
            -- 2627): only a full rollback is possible. INSERT...EXEC
            -- callers surface Msg 3915 instead of the original error;
            -- that path is unrecoverable by design, so it stays loud.
            ROLLBACK TRANSACTION;

        -- 2627 = unique constraint violation, 2601 = unique index
        -- violation: this key was already claimed by a concurrent
        -- or earlier call. Anything else is a real failure.
        IF @ErrorNumber NOT IN (2627, 2601) THROW;

        DECLARE @StoredHash binary(32), @StoredOrderId int;
        SELECT @StoredHash = RequestHash, @StoredOrderId = OrderId
        FROM dbo.IdempotencyKeys
        WHERE AccountId = @AccountId AND IdempotencyKey = @IdempotencyKey;

        IF @StoredHash IS NULL
            -- The winner's row vanished (cleanup raced us): the caller
            -- can safely retry the whole operation with the same key.
            THROW 50003, 'IdempotencyKey claim disappeared; retry.', 1;

        IF @StoredHash <> @RequestHash
            THROW 50002, 'IdempotencyKey reused with a different request.', 1;

        -- Same key, same request: replay the original result, charge nothing.
        SELECT @StoredOrderId AS OrderId, CAST(1 AS bit) AS WasReplay;
    END CATCH;
END;
GO

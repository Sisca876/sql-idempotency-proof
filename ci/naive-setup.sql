-- CI version of 00-naive-bug-repro.sql, split for two parallel sessions.
SET NOCOUNT ON;
DROP TABLE IF EXISTS dbo.NaiveOrders;
CREATE TABLE dbo.NaiveOrders
(
    OrderId        int IDENTITY(1,1) PRIMARY KEY,
    AccountId      int NOT NULL,
    IdempotencyKey nvarchar(128) NOT NULL,
    AmountCents    int NOT NULL
);
GO

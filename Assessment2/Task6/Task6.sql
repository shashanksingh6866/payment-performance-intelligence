-- ================================================================================
-- TASK 6 — TEMPORAL CORRECTNESS: POINT-IN-TIME KYC & MERCHANT RISK
-- ================================================================================

-- 1. EXPLANATION: WHY A NAIVE CURRENT-STATE JOIN IS WRONG
-- --------------------------------------------------------------------------------
-- A naive join connects payment transactions directly to the current state of 
-- dimensions (e.g., joining directly to CUSTOMER_KYC or MERCHANT_RISK_SNAPSHOT 
-- without date conditions). 

-- This introduces two severe analytical errors:

-- 1. Current-State Data Leakage (Data Strain):
--    If a customer's KYC status was upgraded from 'MEDIUM' to 'HIGH' risk in June, 
--    a naive join causes all of that customer's historical transactions from January 
--    through April to inherit the June 'HIGH' risk status. This creates a false 
--    historical narrative and misstates past risk exposure.

-- 2. Metric Corruption & Fan-Out Duplication:
--    Since CUSTOMER_KYC is an SCD Type 2 table (multiple rows per customer) and 
--    MERCHANT_RISK_SNAPSHOT contains monthly snapshots (multiple rows per merchant), 
--    a naive join produces a Cartesian product (1:N multiplication). A single 
--    transaction will be duplicated across every historical risk record, corrupting 
--    transaction counts, payment amounts, and executive metrics.

-- Solution (Point-In-Time Auditability):
-- Transactions must be evaluated strictly "as-of" the date/time the transaction 
-- occurred:
-- - For CUSTOMER_KYC: Join using effective timestamp ranges (EFFECTIVE_FROM <= TRANSACTION_TIME < EFFECTIVE_TO).
-- - For MERCHANT_RISK_SNAPSHOT: Join using the latest monthly snapshot available as of the transaction date (SNAPSHOT_MONTH <= DATE_TRUNC('month', TRANSACTION_TIME)).

WITH pit_merchant_risk AS (
    -- Rank merchant risk snapshots so each transaction gets the latest snapshot available ON or BEFORE transaction date
    SELECT 
        t.TRANSACTION_ID,
        mrs.MERCHANT_ID,
        mrs.RISK_SCORE AS PIT_MERCHANT_RISK_SCORE,
        mrs.RISK_BAND AS PIT_MERCHANT_RISK_BAND,
        mrs.MODEL_VERSION AS PIT_MERCHANT_MODEL_VERSION,
        mrs.SNAPSHOT_DATE AS PIT_MERCHANT_SNAPSHOT_DATE,
        ROW_NUMBER() OVER (
            PARTITION BY t.TRANSACTION_ID 
            ORDER BY mrs.SNAPSHOT_DATE DESC
        ) AS rn
    FROM MILESTONE2.PUBLIC.PAYMENT_TRANSACTION t
    JOIN MILESTONE2.PUBLIC.MERCHANT_RISK_SNAPSHOT mrs
        ON t.MERCHANT_ID = mrs.MERCHANT_ID
       AND mrs.SNAPSHOT_DATE <= DATE(t.TRANSACTION_DATE)
)
SELECT 
    t.TRANSACTION_ID,
    t.TRANSACTION_DATE,
    t.CUSTOMER_ID,
    t.MERCHANT_ID,
    t.AMOUNT,
    t.CURRENCY,
    t.STATUS,

    -- Point-in-Time KYC Effective Attributes (SCD Type 2)
    kyc.KYC_ID,
    kyc.KYC_VERSION,
    kyc.KYC_STATUS AS PIT_KYC_STATUS,
    kyc.RISK_RATING AS PIT_KYC_RISK_RATING,
    kyc.PEP_FLAG AS PIT_KYC_PEP_FLAG,
    kyc.EFFECTIVE_FROM AS KYC_EFFECTIVE_FROM,
    kyc.EFFECTIVE_TO AS KYC_EFFECTIVE_TO,

    -- Point-in-Time Merchant Risk Attributes
    pmr.PIT_MERCHANT_RISK_SCORE,
    pmr.PIT_MERCHANT_RISK_BAND,
    pmr.PIT_MERCHANT_MODEL_VERSION,
    pmr.PIT_MERCHANT_SNAPSHOT_DATE

FROM MILESTONE2.PUBLIC.PAYMENT_TRANSACTION t

-- Point-in-Time KYC Join (SCD Type 2 effective range check)
LEFT JOIN MILESTONE2.PUBLIC.CUSTOMER_KYC kyc
    ON t.CUSTOMER_ID = kyc.CUSTOMER_ID
   AND DATE(t.TRANSACTION_DATE) >= kyc.EFFECTIVE_FROM
   AND DATE(t.TRANSACTION_DATE) < kyc.EFFECTIVE_TO

-- Point-in-Time Merchant Risk Join (Latest snapshot as of transaction date)
LEFT JOIN pit_merchant_risk pmr
    ON t.TRANSACTION_ID = pmr.TRANSACTION_ID
   AND pmr.rn = 1;


-- =============================================================================
-- STEP 2: TASK 6 — POINT-IN-TIME KYC & MERCHANT RISK VIEW
-- =============================================================================
CREATE OR REPLACE VIEW MILESTONE2.PUBLIC.VIEW_TRANSACTION_POINT_IN_TIME_RISK AS
WITH PIT_KYC AS (
    SELECT 
        t.TRANSACTION_ID,
        t.CUSTOMER_ID,
        t.TRANSACTION_DATE,
        kyc.KYC_ID,
        kyc.KYC_VERSION,
        COALESCE(kyc.KYC_STATUS, 'UNKNOWN') AS KYC_STATUS_AT_TXN,
        COALESCE(kyc.RISK_RATING, kyc.RISK_BAND, 'UNRATED') AS CUSTOMER_RISK_RATING_AT_TXN,
        COALESCE(kyc.PEP_FLAG, 0) AS PEP_FLAG_AT_TXN
    FROM MILESTONE2.PUBLIC.SILVER_PAYMENT_TRANSACTION t
    LEFT JOIN MILESTONE2.PUBLIC.CUSTOMER_KYC kyc
        ON t.CUSTOMER_ID = kyc.CUSTOMER_ID
       -- Point-in-Time SCD Type 2 Effective Window Condition
       AND CAST(t.TRANSACTION_DATE AS DATE) >= TRY_CAST(COALESCE(kyc.EFFECTIVE_FROM_DATE, kyc.EFFECTIVE_FROM) AS DATE)
       AND (
            kyc.EFFECTIVE_TO_DATE IS NULL 
            OR kyc.EFFECTIVE_TO IS NULL
            OR CAST(t.TRANSACTION_DATE AS DATE) < TRY_CAST(COALESCE(kyc.EFFECTIVE_TO_DATE, kyc.EFFECTIVE_TO) AS DATE)
       )
),
PIT_MERCHANT_RISK AS (
    SELECT 
        t.TRANSACTION_ID,
        t.MERCHANT_ID,
        mrs.SNAPSHOT_MONTH,
        COALESCE(mrs.RISK_CATEGORY, mrs.RISK_RATING, mrs.RISK_BAND, 'MEDIUM') AS MERCHANT_RISK_CATEGORY_AT_TXN,
        COALESCE(mrs.RISK_SCORE, 0.50) AS MERCHANT_RISK_SCORE_AT_TXN
    FROM MILESTONE2.PUBLIC.SILVER_PAYMENT_TRANSACTION t
    LEFT JOIN MILESTONE2.PUBLIC.MERCHANT_RISK_SNAPSHOT mrs
        ON t.MERCHANT_ID = mrs.MERCHANT_ID
       -- As-of Monthly Snapshot Condition
       AND DATE_TRUNC('month', CAST(t.TRANSACTION_DATE AS DATE)) = TRY_CAST(mrs.SNAPSHOT_MONTH AS DATE)
)
SELECT 
    t.TRANSACTION_ID,
    t.TRANSACTION_DATE,
    t.CUSTOMER_ID,
    t.MERCHANT_ID,
    t.CHANNEL_TYPE,
    t.PAYMENT_TYPE,
    t.STATUS AS TRANSACTION_STATUS,
    t.FAILURE_REASON,
    t.AMOUNT_ORIGINAL,
    t.CURRENCY,
    t.PROCESSING_TIME_SEC,
    
    -- Point-in-Time KYC Risk Attributes
    k.KYC_VERSION,
    k.KYC_STATUS_AT_TXN,
    k.CUSTOMER_RISK_RATING_AT_TXN,
    k.PEP_FLAG_AT_TXN,
    
    -- Point-in-Time Merchant Risk Attributes
    m.MERCHANT_RISK_CATEGORY_AT_TXN,
    m.MERCHANT_RISK_SCORE_AT_TXN,
    
    CURRENT_TIMESTAMP() AS EVALUATED_AT

FROM MILESTONE2.PUBLIC.SILVER_PAYMENT_TRANSACTION t
LEFT JOIN PIT_KYC k ON t.TRANSACTION_ID = k.TRANSACTION_ID
LEFT JOIN PIT_MERCHANT_RISK m ON t.TRANSACTION_ID = m.TRANSACTION_ID;
-- 1. Quantify Lateness Categories across the PAYMENT_EVENT table
SELECT 
    CASE 
        WHEN DATEDIFF('second', EVENT_TIME, INGESTED_AT) < 3600 THEN '1. On-Time (< 1 Hour)'
        WHEN DATEDIFF('second', EVENT_TIME, INGESTED_AT) BETWEEN 3600 AND 86400 THEN '2. Moderate Delay (1-24 Hours)'
        WHEN DATEDIFF('second', EVENT_TIME, INGESTED_AT) BETWEEN 86400 AND 259200 THEN '3. Late (1-3 Days)'
        WHEN DATEDIFF('second', EVENT_TIME, INGESTED_AT) > 259200 THEN '4. Severely Late (> 3 Days)'
        ELSE '5. Negative / Clock Skew'
    END AS LATENESS_CATEGORY,
    COUNT(*) AS EVENT_COUNT,
    ROUND(COUNT(*) * 100.0 / SUM(COUNT(*)) OVER (), 2) AS PCT_OF_TOTAL,
    ROUND(MIN(DATEDIFF('minute', EVENT_TIME, INGESTED_AT) / 60.0), 2) AS MIN_DELAY_HOURS,
    ROUND(AVG(DATEDIFF('minute', EVENT_TIME, INGESTED_AT) / 60.0), 2) AS AVG_DELAY_HOURS,
    ROUND(MAX(DATEDIFF('minute', EVENT_TIME, INGESTED_AT) / 60.0), 2) AS MAX_DELAY_HOURS
FROM PAYMENT_EVENT
GROUP BY 1
ORDER BY 1 ASC;

-- 2. Extract Specific Late-Arriving Events (> 24 Hours) for Audit
SELECT 
    e.EVENT_ID,
    e.TRANSACTION_ID,
    e.EVENT_TYPE,
    e.EVENT_TIME,
    e.INGESTED_AT,
    ROUND(DATEDIFF('second', e.EVENT_TIME, e.INGESTED_AT) / 86400.0, 2) AS DELAY_DAYS,
    e.SOURCE_SYSTEM
FROM PAYMENT_EVENT e
WHERE DATEDIFF('day', e.EVENT_TIME, e.INGESTED_AT) >= 1
ORDER BY DELAY_DAYS DESC;


-- PIPELINE ARCHITECTURE 
-- +-----------------------------------+
--                        |    RAW INGESTION LAYER (BRONZE)   |
--                        |       PAYMENT_EVENT Table         |
--                        +-----------------------------------+
--                                          |
--                                          v
--                        +-----------------------------------+
--                        |    DYNAMIC WATERMARK EVALUATOR    |
--                        |  WATERMARK_CONTROL Tracking Table |
--                        | (Captures Max Ingestion & 7d Window)|
--                        +-----------------------------------+
--                                          |
--                                          v
--                        +-----------------------------------+
--                        |   INCREMENTAL STAGING (SILVER)    |
--                        |      SILVER_PAYMENT_EVENT         |
--                        |  Filter: INGESTED_AT >= Window    |
--                        +-----------------------------------+
--                                          |
--                                          v
--                        +-----------------------------------+
--                        |     (GOLD) KPI LAYER RE-MUTATION    |
--                        |   UPSERT via MERGE ON Event Date  |
--                        | Updates Affected Historical Dates |
--                        +-----------------------------------+

-- Step 1: Bronze Layer — Ingestion & Latency ProfilingWhat We Did: Profiled raw event lateness in MILESTONE2.PUBLIC.PAYMENT_EVENT by comparing the business event creation time (EVENT_TIME) against the Snowflake ingestion timestamp (INGESTED_AT).   Key Purpose: Calculated ingestion lag ($\text{INGESTION\_LAG\_HOURS}$) across event types to identify delayed clearing house confirmations, late chargebacks, and network retries.   

--Step 2: Control Layer — Watermark Engine SetupWhat We Did: Created the MILESTONE2.PUBLIC.WATERMARK_CONTROL audit table to store and manage dynamic pipeline state tracking.   Key Purpose: Established a 168-hour (7-day) lookback window based on LAST_PROCESSED_TIME. This guarantees that events arriving up to 7 days late are captured without running expensive full-table historical re-scans.   
--Step 3: Silver Layer — Watermark Filtering & StagingWhat We Did: Built the MILESTONE2.PUBLIC.SILVER_PAYMENT_EVENT table using the dynamic watermark filter predicate (WHERE INGESTED_AT >= Watermark).   Key Purpose: Filtered raw events down to newly arrived and late-arriving records within the 7-day lookback window while enriching each record with an IS_LATE_ARRIVING flag (where lag $> 24$ hours).
--Step 4: Gold Layer — Idempotent Historical ReprocessingWhat We Did: Configured downstream Gold aggregate models (VIEW_KPI_DAILY_PAYMENT_PERFORMANCE) to apply atomic MERGE INTO (UPSERT) logic on REPORTING_DATE (CAST(EVENT_TIME AS DATE)).   Key Purpose: Ensured idempotency—late events automatically update affected past reporting periods without creating duplicate rows or double-counting financial volumes.
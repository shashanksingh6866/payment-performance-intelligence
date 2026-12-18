# payment-performance-intelligence
End-to-end payment performance analytics and data warehousing using Snowflake SQL, Python, and Power BI, featuring Medallion Architecture, data quality validation, KPI reporting, and risk analysis.

A payment analytics and data warehousing project exploring transaction performance, data quality, settlement, chargebacks, and historical risk analysis using Snowflake SQL, Python, and Power BI.

## Project overview

The project examines payment performance across channels and payment types. It includes SQL analyses, a proposed Bronze–Silver–Gold medallion architecture, a Python data quality validator, and a Power BI report.

## Project structure

```text
Assessment2/
├── Task1/       # Business hypotheses and investigation plan
├── Task2/       # Dimensional model and SQL views
├── Task3/       # Data quality checks
├── Task4/       # Payment KPI queries
├── Task5/       # Deterioration and failure analysis
├── Task6/       # Point-in-time KYC and merchant risk
├── Task7/       # Late-arriving events
├── Task8/       # Settlement and chargeback reconciliation
├── Task9/       # Medallion architecture and layer contracts
├── Task10/      # Gold-layer SQL and CSV output
├── Task11.pbix  # Power BI report
├── Task12/      # Python validation and sample reports
├── Task13.txt   # Model review
└── Task14.txt   # Executive decision memo
```

## Key topics

- Transaction-level dimensional modeling and KPI reporting
- Payment success and failure rates and processing latency
- Historical KYC and merchant risk joins
- Data quality, duplicate detection, and reconciliation
- Bronze, Silver, and Gold layer design
- Executive reporting and Power BI visualization

## Tools

- Snowflake SQL
- Python, pandas, NumPy
- Power BI Desktop

## Getting started

1. Open the SQL files in Snowflake and review the required source tables and database names before running queries.
2. Open `Task11.pbix` in Power BI Desktop to inspect the report. Update its data connections if needed.
3. For the Python validator, install dependencies with `python -m pip install pandas numpy`, then review the input paths and configuration in `Task12/Task12.py` before running it.
4. Review the task documents and SQL files for the analysis and design decisions.

## Sharing

Review source data, report connections, and embedded data before publishing. Use only data you have permission to share.

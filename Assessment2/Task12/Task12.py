import os
import logging
from datetime import datetime
import pandas as pd
import numpy as np


# -----------------------------------------------------------------------------
# 1. LOGGING CONFIGURATION
# -----------------------------------------------------------------------------
logging.basicConfig(
    level=logging.INFO,
    format="%(asctime)s [%(levelname)s] %(message)s",
    handlers=[
        logging.FileHandler("dq_validation.log"),
        logging.StreamHandler()
    ]
)
logger = logging.getLogger("GoldDQValidator")


# -----------------------------------------------------------------------------
# 2. MODULAR DATA QUALITY CHECK FUNCTIONS
# -----------------------------------------------------------------------------
def check_nulls(df: pd.DataFrame, required_columns: list) -> dict:
    """Checks for missing/null values in mandatory columns."""
    null_counts = {}
    for col in required_columns:
        if col in df.columns:
            null_count = int(df[col].isnull().sum())
            null_counts[col] = null_count
        else:
            logger.warning(f"Column '{col}' not found for null check.")
    return null_counts


def check_uniqueness(df: pd.DataFrame, primary_key: str) -> dict:
    """Validates primary key uniqueness."""
    if primary_key not in df.columns:
        logger.error(f"Primary key '{primary_key}' missing from DataFrame.")
        return {"primary_key": primary_key, "duplicate_count": -1, "passed": False}
    
    dup_count = int(df.duplicated(subset=[primary_key]).sum())
    return {
        "primary_key": primary_key,
        "duplicate_count": dup_count,
        "passed": dup_count == 0
    }


def check_value_ranges(df: pd.DataFrame, range_rules: dict) -> dict:
    """Validates numeric column ranges (e.g., non-negative amounts, probability scores 0-1)."""
    results = {}
    for col, (min_val, max_val) in range_rules.items():
        if col in df.columns:
            out_of_bounds = df[(df[col] < min_val) | (df[col] > max_val)]
            viol_count = int(len(out_of_bounds))
            results[col] = {
                "violations": viol_count,
                "passed": viol_count == 0,
                "expected_range": f"[{min_val}, {max_val}]"
            }
    return results


def check_categorical_values(df: pd.DataFrame, valid_values: dict) -> dict:
    """Validates categorical columns against allowed sets."""
    results = {}
    for col, allowed in valid_values.items():
        if col in df.columns:
            invalid_df = df[~df[col].isin(allowed) & df[col].notnull()]
            viol_count = int(len(invalid_df))
            results[col] = {
                "violations": viol_count,
                "passed": viol_count == 0,
                "allowed_values": allowed
            }
    return results


# -----------------------------------------------------------------------------
# 3. CORE VALIDATION ENGINE & PIPELINE
# -----------------------------------------------------------------------------
def run_gold_dq_pipeline(input_path: str, output_parquet_path: str, report_csv_path: str):
    logger.info("Starting Gold/Silver DQ Validation Pipeline...")
    
    # Error Handling: Data Extraction / Ingestion
    try:
        if input_path.endswith('.parquet'):
            df = pd.read_parquet(input_path)
        elif input_path.endswith('.csv'):
            df = pd.read_csv(input_path)
        else:
            raise ValueError(f"Unsupported file format for input: {input_path}")
        logger.info(f"Successfully loaded dataset with {len(df)} rows and {len(df.columns)} columns.")
    except Exception as e:
        logger.error(f"Failed to read input file '{input_path}': {str(e)}")
        raise


    # Define DQ Rule Specifications
    mandatory_cols = ["TRANSACTION_ID", "TRANSACTION_DATE", "CUSTOMER_ID", "AMOUNT_INR", "STATUS"]
    pk_col = "TRANSACTION_ID"
    range_rules = {
        "AMOUNT_INR": (0.01, 100000000.0),
        "TRANSACTION_RISK_SCORE": (0.0, 1.0),
        "PROCESSING_TIME_SEC": (0.0, 300.0)
    }
    allowed_categories = {
        "STATUS": ["SUCCESS", "FAILED", "PENDING", "REJECTED"],
        "CHANNEL": ["API", "MOBILE", "WEB", "POS"]
    }


    # Execute DQ Checks
    logger.info("Executing modular DQ checks...")
    null_results = check_nulls(df, mandatory_cols)
    uniq_results = check_uniqueness(df, pk_col)
    range_results = check_value_ranges(df, range_rules)
    cat_results = check_categorical_values(df, allowed_categories)


    # Compile DQ Summary Report
    summary_rows = []
    
    # Null summary
    for col, count in null_results.items():
        summary_rows.append({
            "Check_Type": "NULL_CHECK",
            "Target_Column": col,
            "Violation_Count": count,
            "Status": "PASS" if count == 0 else "FAIL",
            "Details": f"Found {count} null values."
        })
        
    # Uniqueness summary
    summary_rows.append({
        "Check_Type": "UNIQUENESS_CHECK",
        "Target_Column": uniq_results["primary_key"],
        "Violation_Count": uniq_results["duplicate_count"],
        "Status": "PASS" if uniq_results["passed"] else "FAIL",
        "Details": f"Found {uniq_results['duplicate_count']} duplicate key rows."
    })
    
    # Range summary
    for col, res in range_results.items():
        summary_rows.append({
            "Check_Type": "RANGE_CHECK",
            "Target_Column": col,
            "Violation_Count": res["violations"],
            "Status": "PASS" if res["passed"] else "FAIL",
            "Details": f"Expected range {res['expected_range']}."
        })


    # Categorical summary
    for col, res in cat_results.items():
        summary_rows.append({
            "Check_Type": "VALID_VALUE_CHECK",
            "Target_Column": col,
            "Violation_Count": res["violations"],
            "Status": "PASS" if res["passed"] else "FAIL",
            "Details": f"Allowed: {res['allowed_values']}."
        })


    dq_summary_df = pd.DataFrame(summary_rows)
    
    # Write DQ Summary Report to CSV
    try:
        dq_summary_df.to_csv(report_csv_path, index=False)
        logger.info(f"DQ Summary Report written successfully to '{report_csv_path}'.")
    except Exception as e:
        logger.error(f"Failed to write DQ report: {str(e)}")


    # Add Audit Metadata and Write Validated Parquet Output
    try:
        df["DQ_VALIDATED_AT"] = pd.Timestamp.now()
        df["DQ_STATUS"] = np.where(
            (df[mandatory_cols].notnull().all(axis=1)) & (~df.duplicated(subset=[pk_col])),
            "PASSED",
            "FLAGGED"
        )
        
        df.to_parquet(output_parquet_path, index=False, engine="pyarrow", compression="snappy")
        logger.info(f"Validated Parquet output saved to '{output_parquet_path}'.")
    except Exception as e:
        logger.error(f"Failed to write Parquet output: {str(e)}")
        raise


    logger.info("DQ Validation Pipeline completed successfully.")
    return dq_summary_df


# -----------------------------------------------------------------------------
# 4. EXECUTION / DEMO RUNNER
# -----------------------------------------------------------------------------
if __name__ == "__main__":
    # Example Mock Run for Testing/Verification
    sample_data = {
        "TRANSACTION_ID": [f"TXN_{1000+i}" for i in range(100)],
        "TRANSACTION_DATE": [datetime.now().strftime("%Y-%m-%d %H:%M:%S")] * 100,
        "CUSTOMER_ID": [f"CUST_{i%10}" for i in range(100)],
        "AMOUNT_INR": np.random.uniform(10.0, 50000.0, 100),
        "STATUS": ["SUCCESS" if i % 8 != 0 else "FAILED" for i in range(100)],
        "CHANNEL": ["MOBILE" if i % 2 == 0 else "API" for i in range(100)],
        "TRANSACTION_RISK_SCORE": np.random.uniform(0.0, 0.95, 100),
        "PROCESSING_TIME_SEC": np.random.uniform(0.1, 4.5, 100)
    }
    
    input_file = "gold_extract_sample.csv"
    output_parquet = "gold_validated_output.parquet"
    dq_report = "dq_summary_report.csv"
    
    # Generate temporary sample file
    pd.DataFrame(sample_data).to_csv(input_file, index=False)
    
    # Run the pipeline
    summary = run_gold_dq_pipeline(input_file, output_parquet, dq_report)
    print("\n--- GENERATED DQ SUMMARY REPORT ---")
    print(summary.to_string())
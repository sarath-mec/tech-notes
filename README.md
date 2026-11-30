# tech-notes

Technical write-ups, white papers and working notes from data-engineering projects over the years.
Each folder is one topic, prefixed with the year it was written.

| Year | Topic | What's inside |
|------|-------|---------------|
| 2013 | [OBIEE Data Security with Oracle VPD](2013-obiee-vpd-data-security/) | Moving OBIEE data-level security out of the RPD into the database with Oracle Virtual Private Database: application context, policy functions, `DBMS_RLS` policies, passing the OBIEE user through connection pool scripts, cache safety, and lessons learned. |
| 2013 | [BI Apps DW Scanner](2013-biapps-dw-scanner/) | PL/SQL data-quality scanner for the Oracle BI Applications warehouse, from the year BI Apps moved from Informatica/DAC to ODI. It checks `*_WID` orphans and unspecified keys, `INTEGRATION_ID` uniqueness, SCD Type 2 history and exchange rates across every `W_*` table, using metadata-driven dynamic SQL that checks every column of a table in **one parse and one scan**, across multiple threads. Includes a [walkthrough of the dynamic SQL](2013-biapps-dw-scanner/Dynamic%20SQL%20Explained.md) and a companion real-time calendar dimension built from a single SQL statement and joined by time range instead of a `DATE_WID`, for OBIEE directly on EBS without a nightly batch. |
| 2018 | [Spark GraphX BOM Explosion](2018-spark-graphx-bom-explosion/) | White paper on exploding hierarchical Bill of Materials data in Hadoop/Spark with GraphX and the Pregel API, the way Oracle's `CONNECT BY` does it (LEVEL, PATH, rolled-up quantities). Includes Scala code, a line-by-line [code explanation](2018-spark-graphx-bom-explosion/Code%20Explanation.md), and sample input/output data. |
| 2021 | [Google Cloud DLP](2021-google-cloud-dlp/DLP.md) | Overview of Google Cloud Data Loss Prevention: a reference architecture, infoTypes and likelihood, inspection jobs, de-identification (masking, redaction, crypto-based tokenization), and pricing. |
| 2024 | [Document AI Layout Parser](2024-docai-layout-parser/) | Notebook that rebuilds Google Cloud Document AI output (flat blocks, paragraphs, lines and tokens linked by text offsets) into a nested page → block → paragraph → line → token tree with rotated bounding boxes. Includes sample PDFs and JSON responses for several pretrained and custom processors. |

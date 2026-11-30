# 📓 tech-notes

👋 Hi, I'm **Sarath**, a data engineer. This is my notebook of technical write-ups, white papers and working notes, collected from more than a decade of data-engineering projects: from Oracle BI and PL/SQL 🗄️, through Hadoop and Spark 🐘, to Google Cloud and BigQuery ☁️.

I wrote these to remember how I solved things, and I'm sharing them in case they save someone else a few late nights. 🌙 The code is old in places, but the ideas still hold up. Borrow them freely!

## 🗂️ Topics by year

Each folder is one topic, prefixed with the year it was written. Topics marked ↗ live in their own repo on [github.com/sarath-mec](https://github.com/sarath-mec?tab=repositories).

| Year | Topic | What's inside |
|------|-------|---------------|
| 2013 | 🔐 [OBIEE Data Security with Oracle VPD](2013-obiee-vpd-data-security/) | Moving OBIEE data-level security out of the RPD into the database with Oracle Virtual Private Database: application context, policy functions, `DBMS_RLS` policies, passing the OBIEE user through connection pool scripts, cache safety, and lessons learned. |
| 2013 | 🔎 [BI Apps DW Scanner](2013-biapps-dw-scanner/) | PL/SQL data-quality scanner for the Oracle BI Applications warehouse, from the year BI Apps moved from Informatica/DAC to ODI. It checks `*_WID` orphans and unspecified keys, `INTEGRATION_ID` uniqueness, SCD Type 2 history and exchange rates across every `W_*` table, using metadata-driven dynamic SQL that checks every column of a table in **one parse and one scan**, across multiple threads. Includes a [walkthrough of the dynamic SQL](2013-biapps-dw-scanner/Dynamic%20SQL%20Explained.md) and a companion real-time calendar dimension built from a single SQL statement and joined by time range instead of a `DATE_WID`, for OBIEE directly on EBS without a nightly batch. |
| 2017 | 🐳 [smks-docker-hdp](https://github.com/sarath-mec/smks-docker-hdp) ↗ | A Hadoop cluster in Docker: a customised Hortonworks Data Platform (HDP) setup for learning and testing the Hadoop ecosystem locally. Separate repo, archived. |
| 2018 | 🕸️ [Spark GraphX BOM Explosion](2018-spark-graphx-bom-explosion/) | White paper on exploding hierarchical Bill of Materials data in Hadoop/Spark with GraphX and the Pregel API, the way Oracle's `CONNECT BY` does it (LEVEL, PATH, rolled-up quantities). Includes Scala code, a line-by-line [code explanation](2018-spark-graphx-bom-explosion/Code%20Explanation.md), and sample input/output data. |
| 2021 | 🛡️ [Google Cloud DLP](2021-google-cloud-dlp/DLP.md) | Overview of Google Cloud Data Loss Prevention: a reference architecture, infoTypes and likelihood, inspection jobs, de-identification (masking, redaction, crypto-based tokenization), and pricing. |
| 2023 | 📊 [looker_iot](https://github.com/sarath-mec/looker_iot) ↗ | Looker dashboards, LookML and custom visualizations: HTML KPI tile plugins, nested-hierarchy explores in BigQuery with level-aware LookML fields. Separate repo, archived. |
| 2023 | 🔄 [aws-dms-sample-oracle-db](https://github.com/sarath-mec/aws-dms-sample-oracle-db) ↗ | Oracle sample database scripts for testing AWS DMS and SCT. Separate repo, archived. |
| 2024 | 📄 [Document AI Layout Parser](2024-docai-layout-parser/) | Notebook that rebuilds Google Cloud Document AI output (flat blocks, paragraphs, lines and tokens linked by text offsets) into a nested page → block → paragraph → line → token tree with rotated bounding boxes. Includes sample PDFs and JSON responses for several pretrained and custom processors. |
| 2024 | ✍️ [hocr-proofreader](https://github.com/sarath-mec/hocr-proofreader) ↗ | Browser-based tool to proofread and correct hOCR OCR output side by side with the scanned page. Separate repo, archived. |

## ✅ Data Validation Repos

Tools for validating data between source and target databases during migrations. diffdb-core is the current one; the other two are earlier versions it replaced.

| Repo | What it is | Status |
|------|------------|--------|
| ⚖️ [diffdb-core](https://github.com/sarath-mec/diffdb-core) | Cross-database table diffing by recursive checksum bisection, with YAML SQL dialects. | 🟢 Active |
| 🦩 [ibis-dv-tool](https://github.com/sarath-mec/ibis-dv-tool) | Ibis-based database-wide source vs target validation: fuzzy schema mapping plus batched detailed/summary checks. | 📦 Archived → diffdb-core |
| 🧮 [simple-dv-tool](https://github.com/sarath-mec/simple-dv-tool) | Aggregate-based data validation for migrations (Hive/MySQL/BigQuery → BigQuery). | 📦 Archived → diffdb-core |

## 🤝 Say hello

Found something useful, spotted a mistake, or have a question? Feel free to open an issue. ⭐ Stars are always appreciated!

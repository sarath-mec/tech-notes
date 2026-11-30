DECLARE
  L_COUNT NUMBER;
  L_SCHEMA VARCHAR2(100);
BEGIN
  --
  --Check the status of previous run
  --
  SELECT STATUS INTO L_COUNT FROM X_DWS_STATUS;
  IF L_COUNT = 0 THEN
    --
    --Lock the Run
    --
    UPDATE X_DWS_STATUS
    SET STATUS = -1,
        LOG_MSG = 'SETUP',
        MAIN_MSG = 'Running Setup'
    WHERE STATUS = 0;
    COMMIT;
    --
    --Insert Master Tables into #MODULE#
    --
    INSERT INTO X_DWS_MASTER
    SELECT '#MODULE#', T.OWNER||'.'||T.TABLE_NAME, 'PROCESS', '', '', NULL, T.OWNER
    FROM ALL_TABLES T
    WHERE REGEXP_LIKE(T.TABLE_NAME, '^W.+_(D|F|A|DH|H)$')
    AND NOT EXISTS (SELECT 1 FROM X_DWS_MODULE
                    WHERE TABLE_NAME = T.TABLE_NAME
                    AND SCHEMA = T.OWNER);
    --
    --Select the BIAPPS schema, if overidden in PARAM select same
    --
    SELECT NVL(MAX((SELECT MASTER_SCHEMA FROM X_DWS_PARAM)),
               DECODE(COUNT(*), 2, USER, MAX(SCHEMA)))
    INTO L_SCHEMA
    FROM
        (SELECT SCHEMA,
          COUNT(*) COUNT
        FROM X_DWS_MODULE
        GROUP BY SCHEMA
        ORDER BY 2 DESC)
    WHERE ROWNUM = 1 OR SCHEMA = USER;
    --
    --Delete Non BIAPPS schema tables
    --
    DELETE FROM X_DWS_MODULE
    WHERE SCHEMA  <> L_SCHEMA;
    --
    --Remove the schema from the table name
    --
    UPDATE X_DWS_MODULE
    SET TABLE_NAME = REPLACE(TABLE_NAME, SCHEMA||'.')
    WHERE INSTR(TABLE_NAME,'.') > 0;
    --
    --Insert the SCDII_CHECK rows
    --
    INSERT INTO X_DWS_MASTER
    SELECT 'SCDII_CHECK', T.TABLE_NAME, U.COLUMN_NAME, '', 'Yes', NULL, NULL
    FROM X_DWS_MODULE T, ALL_TAB_COLUMNS U
    WHERE REGEXP_LIKE(U.COLUMN_NAME, 'CURRENT_FL(A)?G')
    AND T.TABLE_NAME = U.TABLE_NAME
    AND T.SCHEMA = U.OWNER
    AND NOT EXISTS (SELECT 1 FROM X_DWS_CHECK
                    WHERE TABLE_NAME = T.TABLE_NAME
                    AND COLUMN_NAME = U.COLUMN_NAME);
    --
    --Insert the ROW_WID_CHECK rows
    --
    INSERT INTO X_DWS_MASTER
    SELECT 'ROW_WID_CHECK', T.TABLE_NAME, U.COLUMN_NAME, '', 'Yes', NULL, NULL
    FROM X_DWS_MODULE T, ALL_TAB_COLUMNS U
    WHERE U.COLUMN_NAME = 'ROW_WID'
    AND T.TABLE_NAME = U.TABLE_NAME
    AND T.SCHEMA = U.OWNER
    AND NOT EXISTS (SELECT 1 FROM X_DWS_CHECK
                    WHERE TABLE_NAME = T.TABLE_NAME
                    AND COLUMN_NAME = U.COLUMN_NAME);
    --
    --Insert the EXCHG_RATE_CHECK rows
    --
    INSERT INTO X_DWS_MASTER
    SELECT 'EXCHG_RATE_CHECK', T.TABLE_NAME, U.COLUMN_NAME, '', 'Yes', NULL, NULL
    FROM X_DWS_MODULE T, ALL_TAB_COLUMNS U
    WHERE REGEXP_LIKE(U.COLUMN_NAME, '(LOC|GLOBAL[[:digit:]]?)_EXCH(ANGE|G)?_R(A)?T(E)?[[:digit:]]?$')
    AND T.TABLE_NAME = U.TABLE_NAME
    AND T.SCHEMA = U.OWNER
    AND NOT EXISTS (SELECT 1 FROM X_DWS_CHECK
                    WHERE TABLE_NAME = T.TABLE_NAME
                    AND COLUMN_NAME = U.COLUMN_NAME);
    --
    --Insert the WID_CHECK rows
    --
    INSERT INTO X_DWS_MASTER
    SELECT 'WID_CHECK', T.TABLE_NAME, U.COLUMN_NAME, '', 'Yes', NULL, NULL
    FROM X_DWS_MODULE T, ALL_TAB_COLUMNS U
    WHERE U.COLUMN_NAME LIKE '%|_WID' escape '|'
    AND T.TABLE_NAME = U.TABLE_NAME
    AND T.SCHEMA = U.OWNER
    AND U.COLUMN_NAME != 'ROW_WID'
    AND U.COLUMN_NAME NOT IN ('CHANGED_BY_WID', 'CREATED_BY_WID', 'CREATION_DATE_WID', 'LAST_UPDATED_BY_WID')
    AND NOT EXISTS (SELECT 1 FROM X_DWS_CHECK
                    WHERE TABLE_NAME = T.TABLE_NAME
                    AND COLUMN_NAME = U.COLUMN_NAME);
    --
    --Update ETL_CHECK
    --
    UPDATE X_DWS_CHECK
    SET RESULT_TYPE = 'ETL_CHECK'
    WHERE COLUMN_NAME = 'ETL_PROC_WID'
    AND RESULT_TYPE = 'WID_CHECK';
    --
    --Delete the removed tables from master
    --
    DELETE FROM X_DWS_MODULE M
    WHERE NOT EXISTS (SELECT 1 FROM ALL_TABLES U
                      WHERE U.TABLE_NAME = M.TABLE_NAME
                      AND U.OWNER = L_SCHEMA);
    --
    --Delete the removed columns from master
    --
    DELETE FROM X_DWS_CHECK M
    WHERE NOT EXISTS (SELECT 1 FROM ALL_TAB_COLUMNS U
                      WHERE U.TABLE_NAME = M.TABLE_NAME
                      AND U.OWNER = L_SCHEMA
                      AND (U.COLUMN_NAME = M.COLUMN_NAME OR M.RESULT_TYPE = 'INTEGRATION_CHECK'));
    --
    --Insert INTEGRATION_CHECK rows for all tables with or without INTEGRATION_ID
    --
    INSERT INTO X_DWS_MASTER
    SELECT 'INTEGRATION_CHECK', T.TABLE_NAME, 'INTEGRATION_ID', '', 'Yes', NULL, NULL
    FROM X_DWS_MODULE T
    WHERE NOT EXISTS (SELECT 1 FROM X_DWS_CHECK
                      WHERE TABLE_NAME = T.TABLE_NAME
                      AND RESULT_TYPE = 'INTEGRATION_CHECK');
    COMMIT;
    --
    --Check if setup data exist
    --
    SELECT COUNT(*) INTO L_COUNT FROM X_DWS_TMP WHERE ROWNUM = 1;
    IF L_COUNT = 1 THEN
      --
      --Update Subject Area from Setup
      --
      UPDATE X_DWS_MODULE M
      SET MODULE = (SELECT MAX(PARAM) FROM X_DWS_TMP WHERE UPDATE_TYPE='MODULE' AND TABLE_NAME = M.TABLE_NAME)
      WHERE MODULE IS NULL;
      --
      --Check if ODI installation
      --
      SELECT COUNT(*) INTO L_COUNT FROM ALL_TABLES U
      WHERE OWNER = (SELECT MAX(SCHEMA) FROM X_DWS_MODULE)
      AND TABLE_NAME = 'W_ETL_EVENT_LOG';
      --Check
      IF L_COUNT > 0 THEN
        --
        --Update FK Flag for FK Full Expression
        --
        UPDATE X_DWS_WID M
        SET ODI_TRACE_FLG = (SELECT MAX(SUBSTR(PARAM,1,1)) FROM X_DWS_TMP WHERE UPDATE_TYPE='ODI_WID_TABLE' AND TABLE_NAME = M.TABLE_NAME AND COLUMN_NAME = M.COLUMN_NAME),
            FK_TAB_COL = (SELECT MAX(SUBSTR(PARAM,3)) FROM X_DWS_TMP WHERE UPDATE_TYPE='ODI_WID_TABLE' AND TABLE_NAME = M.TABLE_NAME AND COLUMN_NAME = M.COLUMN_NAME)
        WHERE FK_TABLE IS NULL;
        --
        --Update FK Table
        --
        UPDATE X_DWS_WID M
        SET FK_TABLE = SUBSTR(FK_TAB_COL, 1, INSTR(FK_TAB_COL,'.')-1)
        WHERE FK_TABLE IS NULL
        AND ODI_TRACE_FLG IN (0,4);
      END IF;
      --
      --Update FK Flag for DAC setup data
      --
      UPDATE X_DWS_WID M
      SET FK_TABLE = (SELECT MAX(PARAM) FROM X_DWS_TMP WHERE UPDATE_TYPE='WID_TABLE' AND TABLE_NAME = M.TABLE_NAME AND COLUMN_NAME = M.COLUMN_NAME),
          ODI_TRACE_FLG = '3' --Default DWScanner
      WHERE FK_TABLE IS NULL
      AND NVL(ODI_TRACE_FLG,'3') IN ('-1','-2','-4','-5','-6', '3')
      AND EXISTS (SELECT 1 FROM X_DWS_TMP WHERE UPDATE_TYPE='WID_TABLE' AND TABLE_NAME = M.TABLE_NAME AND COLUMN_NAME = M.COLUMN_NAME);
      --
      --Delete the Setup temp data
      --
      DELETE FROM X_DWS_TMP;
      COMMIT;
    END IF;
    --
    --Update Custom Subject Area
    --
    UPDATE X_DWS_MODULE
    SET MODULE = 'Custom'
    WHERE TABLE_NAME LIKE ('WC%')
    AND MODULE IS NULL;
    --
    --Update Others Subject Area
    --
    UPDATE X_DWS_MODULE
    SET MODULE = 'Other'
    WHERE MODULE IS NULL;
    --
    --Unlock the run
    --
    UPDATE X_DWS_STATUS
    SET STATUS = 0,
        LOG_MSG = 'SETUP',
        MAIN_MSG = 'Completed Setup'
    WHERE STATUS = -1;
  END IF;
  COMMIT;
END;
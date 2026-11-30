DECLARE
  --
  L_RUN_ID            NUMBER := TO_NUMBER(?);
  L_THREADID          NUMBER := ?;
  L_START_TM          DATE := SYSDATE;
  L_LOG_DATE          DATE;
  L_TAB_NAME          VARCHAR2(100);
  L_TAB_OWNER         VARCHAR2(100);
  L_STATEMENT         NUMBER;
  L_TOTAL_COUNT       NUMBER;
  L_MSG_SEQ           NUMBER := 0;
  --
  DYN_STMT0           VARCHAR2(30000);
  DYN_STMT1           CLOB;
  L_COMMENT           VARCHAR2(3000);
  C_STDCOLUMN         VARCHAR2(400);
  C_INDCOLUMN         VARCHAR2(400);
  --LOG
  L_COUNT_ALL         NUMBER;
  L_COUNT_OTR         NUMBER;
  L_NO_DATA           NUMBER;
  L_COUNT_SCD         NUMBER;
  L_STD_COL           NUMBER;
  L_IND_COL           NUMBER;
  L_ROW_ZERO          NUMBER;
  L_INVALID           NUMBER;
  L_DUP_FLG           NUMBER := 0;
  L_EXTRA_FLG         NUMBER := 0;
  --
  L_PRM_FLG           NUMBER;
  L_UNQ_FLG           NUMBER;
  L_DYN_FLG           NUMBER;
  L_ADD_CHAR0         VARCHAR2(400);
  L_ADD_CHAR1         VARCHAR2(400);
  --COL_CHECK
  C_ROW_WID           VARCHAR2(10);
  C_CURR_FLAG         VARCHAR2(30);
  C_DATASRC_NUM       VARCHAR2(30);
  C_INTEGRATION       VARCHAR2(30);
  C_EFF_FM_DT         VARCHAR2(30);
  C_EFF_TO_DT         VARCHAR2(30);
  --
  L_ROW_WID_SCAN      NUMBER;
  L_EXCH_RATE_SCAN    NUMBER;
  L_INTEGRATION_SCAN  NUMBER;
  --Main Query
  CURSOR C_TAB IS
    SELECT TABLE_NAME,
           NVL((SELECT DECODE(SCAN_FLAG, 'Yes', 'Y', 'N') FROM X_DWS_CHECK
                WHERE TABLE_NAME = A.TABLE_NAME
                AND RESULT_TYPE = 'INTEGRATION_CHECK'), 'N') AS INTEGRATION_CHECK,
           NVL((SELECT DECODE(SCAN_FLAG, 'Yes', 'Y', 'N') FROM X_DWS_CHECK
                WHERE TABLE_NAME = A.TABLE_NAME
                AND RESULT_TYPE = 'ROW_WID_CHECK'), 'N') AS ROW_WID_CHECK,
           NVL((SELECT DECODE(SCAN_FLAG, 'Yes', 'Y', 'N') FROM X_DWS_CHECK
                WHERE TABLE_NAME = A.TABLE_NAME
                AND RESULT_TYPE = 'SCDII_CHECK'), 'N') AS SCDII_CHECK,
           NVL((SELECT DECODE(SCAN_FLAG, 'Yes', 'Y', 'N') FROM X_DWS_CHECK
                WHERE TABLE_NAME = A.TABLE_NAME
                AND RESULT_TYPE = 'DATASOURCE_CHECK'), 'N') AS DATASOURCE_CHECK,
                A.PERCENTAGE PERCENT,
                A.SCHEMA AS TABLE_OWNER
    FROM X_DWS_MODULE A
    WHERE THREAD IS NOT NULL
    AND THREAD = L_THREADID||'-WAITING'
    ORDER BY A.PERCENTAGE;
  --
  CURSOR C_TAB_COL(c_table_name VARCHAR2, c_table_owner VARCHAR2) IS
    SELECT TABLE_NAME,
           COLUMN_NAME,
           RESULT_TYPE,
           FK_TABLE, 
           NVL(CASE WHEN ODI_TRACE_FLG IN (0,4,5) THEN REPLACE(FK_TAB_COL,FK_TABLE||'.') END,'ROW_WID') FK_COLUMN
    FROM X_DWS_CHECK A
    WHERE RESULT_TYPE IN ('EXCHG_RATE_CHECK', 'WID_CHECK', 'ETL_CHECK')
    AND SCAN_FLAG = 'Yes'
    AND EXISTS (SELECT 1 FROM ALL_TAB_COLUMNS
                WHERE TABLE_NAME = A.TABLE_NAME
                AND COLUMN_NAME = A.COLUMN_NAME
                AND OWNER = c_table_owner)
    AND TABLE_NAME = c_table_name
    ORDER BY 1,2;
  --
  CURSOR C_INDEX_CHECK(c_table_name VARCHAR2, c_column_name VARCHAR2, c_table_owner VARCHAR2) IS
  SELECT UIC.INDEX_NAME 
  FROM ALL_IND_COLUMNS UIC
  WHERE UIC.COLUMN_POSITION = 1
  AND UIC.TABLE_OWNER = c_table_owner
  AND UIC.TABLE_NAME = c_table_name
  AND UIC.COLUMN_NAME = c_column_name;
  --
  CURSOR C_UNQ_IND(c_table_name VARCHAR2, c_column_name VARCHAR2, c_table_owner VARCHAR2) IS
    --COLUMN_NAME eg: INTEGRATION_ID,BASE_UOM_CODE,CURRENT_FLG,EFFECTIVE_TO_DT,EFFECTIVE_FROM_DT,DATASOURCE_NUM_ID,
    --NULLABLE    eg: BASE_UOM_CODE,CURRENT_FLG,EFFECTIVE_TO_DT,EFFECTIVE_FROM_DT
    --UNIQUE_NULL eg: 2
  WITH INDEX_RESULT AS
    (SELECT *
    FROM ALL_INDEXES UI
    WHERE UI.STATUS    = 'VALID'
    AND UI.UNIQUENESS  = 'UNIQUE'
    AND UI.TABLE_OWNER = c_table_owner
    AND UI.TABLE_NAME  = c_table_name
    AND EXISTS
      (SELECT 1
      FROM ALL_IND_COLUMNS UIC2
      WHERE UIC2.TABLE_OWNER = UI.TABLE_OWNER
      AND UIC2.TABLE_NAME    = UI.TABLE_NAME
      AND UIC2.INDEX_NAME    = UI.INDEX_NAME
      AND UIC2.COLUMN_NAME   = c_column_name
      )
    )
  SELECT INDEX_NAME, COLUMN_NAME, NULLABLE, UNIQUE_NULL
  FROM
    (SELECT
      /*+ FIRST_ROWS */
      UI.INDEX_NAME,
      LISTAGG(UIC.COLUMN_NAME||',','') WITHIN GROUP(ORDER BY UIC.COLUMN_POSITION) COLUMN_NAME,
      LTRIM(RTRIM(REGEXP_REPLACE(LISTAGG(DECODE(UTC.NULLABLE, 'Y', UIC.COLUMN_NAME), ',') WITHIN GROUP(ORDER BY UIC.COLUMN_POSITION), ',+', ','), ','), ',') AS NULLABLE,
      SUM(DECODE(UTC.NULLABLE, 'Y', NULL, 1)) UNIQUE_NULL,
      SUM(CASE WHEN c_column_name = 'INTEGRATION_ID' AND UIC.COLUMN_NAME  IN (C_DATASRC_NUM , C_EFF_FM_DT ) THEN 1 ELSE 0 END) STD_COL_ORDER
    FROM INDEX_RESULT UI,
      ALL_IND_COLUMNS UIC,
      ALL_TAB_COLS UTC
    WHERE UI.TABLE_OWNER = UIC.TABLE_OWNER
    AND UI.TABLE_NAME    = UIC.TABLE_NAME
    AND UI.INDEX_NAME    = UIC.INDEX_NAME
    AND UIC.TABLE_OWNER  = UTC.OWNER
    AND UIC.TABLE_NAME   = UTC.TABLE_NAME
    AND UIC.COLUMN_NAME  = UTC.COLUMN_NAME
    GROUP BY UI.INDEX_NAME
    )
  ORDER BY LENGTH(NULLABLE)-LENGTH(REPLACE(NULLABLE,',','')) DESC NULLS LAST,
    STD_COL_ORDER,
    LENGTH(COLUMN_NAME)-LENGTH(REPLACE(COLUMN_NAME,',','')) DESC;
  --
  CURSOR C_IND_SPACE(c_table_name VARCHAR2, c_table_owner VARCHAR2) IS
  SELECT /*+ FIRST_ROWS */
       CAST(LTRIM(RTRIM(REGEXP_REPLACE(XMLAGG(XMLELEMENT(C, INDEX_NAME||',')).EXTRACT('//text()'), ',+', ','), ','), ',') AS VARCHAR2(4000)) INDEX_NAME
  FROM ALL_TABLES T, ALL_INDEXES I
  WHERE T.TABLE_NAME = I.TABLE_NAME
  AND T.TABLESPACE_NAME =  I.TABLESPACE_NAME
  AND T.TABLE_NAME = c_table_name
  AND T.OWNER = c_table_owner
  AND T.OWNER = I.TABLE_OWNER;
  --
  CURSOR C_RESULTS(c_table_name VARCHAR2) IS
  SELECT TABLE_NAME, COLUMN_NAME, DATASOURCE_NUM_ID, RESULT_TYPE, STATUS,
         COUNT_NULL, COUNT_ZERO, COUNT_OTHER, COUNT_ALL,
          (SELECT MESSAGE FROM X_DWS_MSG
          WHERE TABLE_NAME = V.TABLE_NAME
          AND COLUMN_NAME = V.COLUMN_NAME
          AND RESULT_TYPE = V.RESULT_TYPE
          AND DATASOURCE_NUM_ID = '#') MESSAGE,
         (SELECT ACTION FROM X_DWS_MSG
          WHERE TABLE_NAME = V.TABLE_NAME
          AND COLUMN_NAME = V.COLUMN_NAME
          AND RESULT_TYPE = V.RESULT_TYPE
          AND DATASOURCE_NUM_ID = '#') ACTION
  FROM X_DWS_RESULT V
  WHERE TABLE_NAME = c_table_name
  AND RESULT_TYPE IN ('EXCHG_RATE_CHECK', 'WID_CHECK', 'ETL_CHECK')
  AND COLUMN_NAME <> '#NA'
  AND RUN_ID = L_RUN_ID
  ORDER BY 4,3,2;
  --
  FUNCTION COL_CHECK (c_table_name VARCHAR2, c_column_regex VARCHAR2, c_table_owner VARCHAR2)
  RETURN VARCHAR2 IS
  o_return VARCHAR2(4000);
  BEGIN
    SELECT CAST(RTRIM(XMLAGG(XMLELEMENT(C, COLUMN_NAME||',')).EXTRACT('//text()'), ',') AS VARCHAR2(400))
    INTO o_return FROM ALL_TAB_COLUMNS U
    WHERE REGEXP_LIKE(U.COLUMN_NAME, c_column_regex)
    AND U.TABLE_NAME = c_table_name
    AND U.OWNER = c_table_owner;
    RETURN o_return;
  EXCEPTION
    WHEN OTHERS THEN
      RETURN NULL;
  END;
  --
  --Validate an object name before it is concatenated into dynamic SQL
  FUNCTION IS_SQL_NAME (c_name VARCHAR2)
  RETURN BOOLEAN IS
  o_name VARCHAR2(400);
  BEGIN
    IF c_name IS NULL THEN
      RETURN FALSE;
    END IF;
    o_name := DBMS_ASSERT.SIMPLE_SQL_NAME(c_name);
    RETURN TRUE;
  EXCEPTION
    WHEN OTHERS THEN
      RETURN FALSE;
  END;
  --
  PROCEDURE LOG_MSG (c_result_type VARCHAR2, c_table_name VARCHAR2,
                     c_column_name VARCHAR2, c_data_id VARCHAR2,
                     c_msg_param VARCHAR2, c_msg_log CLOB DEFAULT NULL)
  IS
  BEGIN
    L_MSG_SEQ := L_MSG_SEQ + 1;
    INSERT INTO X_DWS_MSG VALUES(L_RUN_ID, c_result_type, c_table_name, c_column_name, c_data_id, L_MSG_SEQ,
    c_msg_param||' | ', CASE WHEN c_data_id ='#' THEN c_msg_log WHEN c_msg_log IS NOT NULL THEN c_msg_log||';'||CHR(10) END);
    COMMIT;
  EXCEPTION
   WHEN OTHERS THEN
     LOG_MSG('#EXCEPTION',c_table_name, c_column_name, 'NA', SUBSTR(c_msg_param, 1, 3900), SUBSTR('LOG:'||c_data_id||'|'||SQLERRM, 1, 400));
  END;
  --
  PROCEDURE LOG_DATA (c_result_type VARCHAR2, c_table_name VARCHAR2,
                      c_column_name VARCHAR2, c_data_id VARCHAR2,
                      c_status VARCHAR2, c_all NUMBER, c_invalid NUMBER,
                      c_other NUMBER, c_null NUMBER, c_zero NUMBER)
  IS
  BEGIN
      INSERT INTO X_DWS_RESULT VALUES(L_RUN_ID, c_result_type, c_table_name, c_column_name, c_data_id,
      c_status, c_all, c_invalid, c_other, c_null, c_zero);
    COMMIT;
  END;
  --
  PROCEDURE UPDATE_MODULE (c_table_name VARCHAR2, c_status VARCHAR2, c_where VARCHAR2, c_time NUMBER DEFAULT NULL) IS
  BEGIN
    UPDATE X_DWS_MODULE
    SET THREAD = c_status,
        TIME_TAKEN = NVL(c_time, TIME_TAKEN)
    WHERE TABLE_NAME = NVL(c_table_name, TABLE_NAME)
    AND THREAD = NVL(c_where, THREAD);
    COMMIT;
  END;
  --
  PROCEDURE UPDATE_STATUS (c_percent NUMBER, c_message VARCHAR2, c_log VARCHAR2, c_status NUMBER DEFAULT NULL, c_time NUMBER DEFAULT NULL) IS
  BEGIN
    SELECT TO_DATE(RUN_ID,'YYYYMMDDHH24MI') INTO L_START_TM FROM X_DWS_STATUS WHERE RUN_ID = L_RUN_ID;
    --0 SQL COMPLETE
    --1 RUNNING
    --2 EXCEL COMPLETE
    --3 EXCEPTION
    UPDATE X_DWS_STATUS
    SET STATUS = DECODE(STATUS, 3, 3, 1, NVL(c_status,STATUS)),
        LOG_MSG = NVL(c_log, LOG_MSG),
        MAIN_MSG = NVL(c_message, MAIN_MSG),
        PERCENT = DECODE(c_percent, 100, 100, ROUND(PERCENT+c_percent,3)),
        TIME_TAKEN = ROUND((SYSDATE-L_START_TM)*24*60*60);
    COMMIT;
  END;
BEGIN
  UPDATE X_DWS_PARAM SET VERSION = 'v4.0.0***';
  COMMIT;
  --RUNNING FROM THREAD FOR STATUS = 1 ONLY
  L_STATEMENT := 5;
  IF L_RUN_ID > 0 THEN
    --To get the total table count
    L_TOTAL_COUNT := 0;
    FOR R_TAB IN C_TAB
    LOOP
      L_TOTAL_COUNT  := L_TOTAL_COUNT + 1;
    END LOOP;
    --Main Loop
    FOR R_TAB IN C_TAB
    LOOP
      BEGIN
        L_STATEMENT   := 10;
        L_LOG_DATE    := SYSDATE;
        L_TAB_NAME    := DBMS_ASSERT.SIMPLE_SQL_NAME(R_TAB.TABLE_NAME);
        L_TAB_OWNER   := DBMS_ASSERT.SCHEMA_NAME(R_TAB.TABLE_OWNER);
        --Update Table as Running
        UPDATE_MODULE(L_TAB_NAME, L_THREADID||'-RUNNING', L_THREADID||'-WAITING');
        C_ROW_WID     := '';
        C_INTEGRATION := '';
        C_DATASRC_NUM := '';
        C_CURR_FLAG   := '';
        C_EFF_FM_DT   := '';
        C_EFF_TO_DT   := '';
        C_STDCOLUMN  := '';
        C_INDCOLUMN  := '';
        C_ROW_WID     := COL_CHECK(L_TAB_NAME, '^ROW_WID$', L_TAB_OWNER);
        C_INTEGRATION := COL_CHECK(L_TAB_NAME, '^INTEGRATION_ID$', L_TAB_OWNER);
        C_DATASRC_NUM := COL_CHECK(L_TAB_NAME, '^DATASOURCE_NUM_ID$', L_TAB_OWNER);
        C_EFF_FM_DT   := COL_CHECK(L_TAB_NAME, '^EFFECTIVE_F(R)?(O)?M_D(A)?T(E)?$', L_TAB_OWNER);
        C_CURR_FLAG   := COL_CHECK(L_TAB_NAME, 'CURRENT_FL(A)?G$', L_TAB_OWNER);
        C_EFF_TO_DT   := COL_CHECK(L_TAB_NAME, '^EFFECTIVE_TO_D(A)?T(E)?$', L_TAB_OWNER);
        L_COUNT_ALL   := 0;
        L_COUNT_OTR   := 0;
        L_ADD_CHAR0   := '';
        L_NO_DATA     := 0;
        --getting the total count
        DYN_STMT0 := 'SELECT COUNT(*),'||CASE WHEN C_ROW_WID IS NULL THEN '0 ' ELSE 'COUNT(DECODE(ROW_WID,0,1,NULL)) ' END||
                     'FROM '||L_TAB_OWNER||'.'||L_TAB_NAME||' WHERE ROWNUM <=3'; --Counting for no data loaded
        EXECUTE IMMEDIATE DYN_STMT0 INTO L_COUNT_ALL, L_COUNT_OTR;
        IF L_COUNT_ALL=0 OR (L_COUNT_OTR=1 AND L_COUNT_ALL=1) THEN
          L_NO_DATA := 1;
          L_ADD_CHAR0 := CASE WHEN L_COUNT_OTR=1 THEN 'Only unspecified row loaded' ELSE 'No data loaded' END;
        END IF;
        L_STATEMENT := 15;
        --Get Advanced WID parameter
        SELECT DECODE(BITAND(SCAN_FLAG_BIT,1), 1, 1, 0),
               DECODE(BITAND(SCAN_FLAG_BIT,2), 2, 1, 0),
               DECODE(BITAND(SCAN_FLAG_BIT,4), 4, 1, 0)
        INTO L_ROW_WID_SCAN, L_EXCH_RATE_SCAN, L_INTEGRATION_SCAN
        FROM X_DWS_PARAM;
        --Duplicate-key check on INTEGRATION_ID is driven by scan bit 4
        L_DUP_FLG := L_INTEGRATION_SCAN;
        --INTEGRATION_CHECK column check
        IF C_INTEGRATION IS NULL THEN
          LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'INTEGRATION_ID not present');
        END IF;
        --ROW_WID_CHECK column check
        IF C_ROW_WID IS NULL THEN
          IF REGEXP_LIKE(L_TAB_NAME, '_D(H)?$') THEN
            LOG_MSG('ROW_WID_CHECK',L_TAB_NAME, '#METADATA#', 'NA', 'ROW_WID not present in dimension');
          END IF;
          IF L_ADD_CHAR0 IS NOT NULL THEN
            LOG_MSG('ROW_WID_CHECK',L_TAB_NAME, '#NA', 'NA', L_ADD_CHAR0);
            LOG_DATA('ROW_WID_CHECK',L_TAB_NAME, '#NA', 'NA', 'SKIPPED', L_COUNT_ALL, 0, 0, 0, 0);
          END IF;
        END IF;
        --INTEGRATION_CHECK ETL_PROC_WID column check
        C_STDCOLUMN := COL_CHECK(L_TAB_NAME, '^ETL_PROC_WID', L_TAB_OWNER);
        IF C_INTEGRATION IS NOT NULL AND C_STDCOLUMN IS NULL THEN
          LOG_MSG('ETL_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'ETL_PROC_WID not present');
        END IF;
        --INTEGRATION_CHECK DATASOURCE_NUM_ID column check
        IF C_INTEGRATION IS NOT NULL AND C_DATASRC_NUM IS NULL THEN
          LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'DATASOURCE_NUM_ID not present');
        END IF;
        L_STATEMENT := 20;
        --SCDII_CHECK column check
        IF R_TAB.SCDII_CHECK = 'Y' AND C_CURR_FLAG IS NOT NULL THEN
          L_COUNT_SCD := 1;
          IF C_INTEGRATION IS NOT NULL THEN
            IF C_EFF_FM_DT IS NOT NULL THEN
              IF C_EFF_TO_DT IS NULL THEN
                LOG_MSG('SCDII_CHECK',L_TAB_NAME, '#METADATA#', 'NA', 'Mandatory column missing: EFFECTIVE_TO_DATE');
                L_COUNT_SCD := NULL; --cannot do validation
              END IF;
            ELSE
              LOG_MSG('SCDII_CHECK',L_TAB_NAME, '#METADATA#', 'NA', 'Mandatory column missing : EFFECTIVE_FROM_DATE');
              L_COUNT_SCD := NULL; --cannot do validation
            END IF;
          ELSE
            LOG_MSG('SCDII_CHECK',L_TAB_NAME, '#METADATA#', 'NA', 'Mandatory column missing : INTEGRATION_ID');
            L_COUNT_SCD := NULL; --cannot do validation
          END IF;
        END IF;
        --EXCHANGE_RATE column check
        C_STDCOLUMN := COL_CHECK(L_TAB_NAME, '(LOC|GLOBAL[[:digit:]]?)_EXCH(ANGE|G)?_R(A)?T(E)?[[:digit:]]?$', L_TAB_OWNER);
        IF C_STDCOLUMN IS NOT NULL THEN
          L_INVALID := 1;
          IF C_DATASRC_NUM IS NULL THEN
            LOG_MSG('EXCHG_RATE_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'Mandatory column missing: DATASOURCE_NUM_ID');
            L_INVALID := -1; --cannot do extra validation
          END IF;
          C_STDCOLUMN := COL_CHECK(L_TAB_NAME, 'DOC_CURR_CODE', L_TAB_OWNER);
          IF C_STDCOLUMN IS NULL THEN
            LOG_MSG('EXCHG_RATE_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'Mandatory column missing: DOC_CURR_CODE');
            L_INVALID := -1; --cannot do extra validation
          END IF;
          C_STDCOLUMN := COL_CHECK(L_TAB_NAME, 'LOC_CURR_CODE', L_TAB_OWNER);
          IF C_STDCOLUMN IS NULL AND L_INVALID = 1 THEN
            LOG_MSG('EXCHG_RATE_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'Mandatory column missing: LOC_CURR_CODE');
            L_INVALID := 0; --cannot do extra validation
          END IF;
        END IF;
        --FOR C_IND_SPACE IN C_IND_SPACE(L_TAB_NAME, L_TAB_OWNER)
        --LOOP
        --  LOG_MSG('INDEX_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'Indexspace same as tablespace-'||C_IND_SPACE.INDEX_NAME);
        --END LOOP;
        --% Completed
        L_STATEMENT := 25;
        UPDATE_STATUS(R_TAB.PERCENT*0.05, 'Running for :MSG: seconds', L_THREADID||':'||L_TAB_NAME||'-'||L_STATEMENT); --5% Completed
        --Run the checks only if data is loaded
        IF L_ADD_CHAR0 IS NOT NULL THEN
          L_STATEMENT := 30;
          LOG_DATA('ROW_WID_CHECK', L_TAB_NAME, NVL(C_ROW_WID, ' '), 'NA', 'SKIPPED', L_COUNT_ALL, 0, 0, 0, 0);
          LOG_MSG('ROW_WID_CHECK', L_TAB_NAME, NVL(C_ROW_WID, ' '), 'NA', L_ADD_CHAR0);
          --Update 100%
          L_STATEMENT := 35;
          UPDATE_STATUS(R_TAB.PERCENT*0.95, 'Running for :MSG: seconds', L_THREADID||':'||L_TAB_NAME||'-'||L_STATEMENT); --100% Completed
        ELSE  --check only if data is loaded
          L_STATEMENT := 40;
          --
          --WID_CHECK, ETL_CHECK and EXCHNG_RATE_CHECK
          --
          L_COUNT_OTR := 0;
          DYN_STMT1   := '';
          DYN_STMT0   := '';
          FOR R_TAB_COL IN C_TAB_COL(L_TAB_NAME, L_TAB_OWNER)
          LOOP
            L_STATEMENT := 45;
            IF R_TAB_COL.RESULT_TYPE IN ('EXCHG_RATE_CHECK', 'WID_CHECK', 'ETL_CHECK') THEN
              L_COMMENT := '';
              L_ADD_CHAR1 := '';
              L_ADD_CHAR0 := '';
              L_COUNT_OTR := L_COUNT_OTR + 1;
              DYN_STMT0 := DYN_STMT0||'COUNT(DECODE('||R_TAB_COL.COLUMN_NAME||',NULL,1,NULL)) C'||L_COUNT_OTR||'_NULL, COUNT(DECODE('||
                           R_TAB_COL.COLUMN_NAME||',0,1,NULL)) C'||L_COUNT_OTR||'_ZERO,'||CHR(10);
              IF R_TAB_COL.RESULT_TYPE = 'EXCHG_RATE_CHECK' THEN
                IF L_INVALID > 0 THEN
                  IF NOT REGEXP_LIKE(R_TAB_COL.COLUMN_NAME, '[[:digit:]]') AND L_INVALID = 1 THEN
                    L_ADD_CHAR1 := 'LOC_CURR_CODE';
                    L_ADD_CHAR0 := 'select 1 from '||L_TAB_OWNER||'.w_exch_rate_g a where a.to_curcy_cd=o.loc_curr_code and '||
                                   'a.from_curcy_cd=o.doc_curr_code and a.datasource_num_id=o.datasource_num_id and a.exch_rate=o.';
                  ELSE
                    IF REGEXP_LIKE(R_TAB_COL.COLUMN_NAME, '1') THEN
                      L_ADD_CHAR1 := '(select max(global1_curr_code) from '||L_TAB_OWNER||'.w_global_curr_g where datasource_num_id=o.datasource_num_id)';
                      L_ADD_CHAR0 := 'select 1 from '||L_TAB_OWNER||'.w_exch_rate_g a,'||L_TAB_OWNER||'.w_global_curr_g b where a.datasource_num_id=b.datasource_num_id '||
                                       'and a.rate_type=b.global1_rate_type and a.to_curcy_cd=b.global1_curr_code and '||
                                       'a.from_curcy_cd=o.doc_curr_code and a.datasource_num_id=o.datasource_num_id and a.exch_rate=o.';
                    ELSIF REGEXP_LIKE(R_TAB_COL.COLUMN_NAME, '2') THEN
                      L_ADD_CHAR1 := '(select max(global2_curr_code) from '||L_TAB_OWNER||'.w_global_curr_g where datasource_num_id=o.datasource_num_id)';
                      L_ADD_CHAR0 := 'select 1 from '||L_TAB_OWNER||'.w_exch_rate_g a,'||L_TAB_OWNER||'.w_global_curr_g b where a.datasource_num_id=b.datasource_num_id '||
                                       'and a.rate_type=b.global2_rate_type and a.to_curcy_cd=b.global2_curr_code and '||
                                       'a.from_curcy_cd=o.doc_curr_code and a.datasource_num_id=o.datasource_num_id and a.exch_rate=o.';
                    ELSIF REGEXP_LIKE(R_TAB_COL.COLUMN_NAME, '3') THEN
                      L_ADD_CHAR1 := '(select max(global3_curr_code) from '||L_TAB_OWNER||'.w_global_curr_g where datasource_num_id=o.datasource_num_id)';
                      L_ADD_CHAR0 := 'select 1 from '||L_TAB_OWNER||'.w_exch_rate_g a,'||L_TAB_OWNER||'.w_global_curr_g b where a.datasource_num_id=b.datasource_num_id '||
                                       'and a.rate_type=b.global3_rate_type and a.to_curcy_cd=b.global3_curr_code and '||
                                       'a.from_curcy_cd=o.doc_curr_code and a.datasource_num_id=o.datasource_num_id and a.exch_rate=o.';
                    END IF;
                  END IF;
                  IF L_ADD_CHAR1 IS NOT NULL AND L_EXCH_RATE_SCAN = 1 THEN
                    L_COMMENT := 'CASE WHEN NVL('||R_TAB_COL.COLUMN_NAME||',0)=0 THEN NULL WHEN DOC_CURR_CODE='||L_ADD_CHAR1||' AND '||
                                 R_TAB_COL.COLUMN_NAME||'<>1 THEN 1 WHEN DOC_CURR_CODE<>'||L_ADD_CHAR1||' AND NOT EXISTS ('||
                                 L_ADD_CHAR0||R_TAB_COL.COLUMN_NAME||') THEN 1 END';
                    DYN_STMT0 := DYN_STMT0||'COUNT('||L_COMMENT||') C'||L_COUNT_OTR||'_OTHER,'||CHR(10);
                    LOG_MSG(R_TAB_COL.RESULT_TYPE, L_TAB_NAME, R_TAB_COL.COLUMN_NAME, '#', '', L_COMMENT);
                    L_COMMENT := 'PROCESS';
                  ELSE
                    DYN_STMT0 := DYN_STMT0||'0 C'||L_COUNT_OTR||'_OTHER,'||CHR(10);
                    L_COMMENT := 'SKIP-INVALID';
                  END IF;
                ELSE
                  DYN_STMT0 := DYN_STMT0||'0 C'||L_COUNT_OTR||'_OTHER,'||CHR(10);
                  L_COMMENT := 'SKIP-INVALID';
                END IF;
              ELSIF R_TAB_COL.RESULT_TYPE = 'ETL_CHECK' THEN
                L_ADD_CHAR1 := 'ETL_PROC_WID';
                L_COMMENT := '';
                DYN_STMT0 := DYN_STMT0||'0 C'||L_COUNT_OTR||'_OTHER,'||CHR(10);
                LOG_MSG(R_TAB_COL.RESULT_TYPE, L_TAB_NAME, R_TAB_COL.COLUMN_NAME, '#', '', L_COMMENT);
                L_COMMENT := 'PROCESS';
              ELSIF R_TAB_COL.RESULT_TYPE = 'WID_CHECK' THEN
                --FK names can come from the user setup sheet: only use valid SQL names
                IF IS_SQL_NAME(R_TAB_COL.FK_TABLE) AND IS_SQL_NAME(R_TAB_COL.FK_COLUMN) THEN
                  FOR R_INDEX_CHECK IN C_INDEX_CHECK(R_TAB_COL.FK_TABLE, R_TAB_COL.FK_COLUMN, L_TAB_OWNER) LOOP
                    IF L_ROW_WID_SCAN = 1 THEN
                      L_ADD_CHAR1 := R_TAB_COL.FK_COLUMN;
                      EXIT;
                    END IF;
                  END LOOP;
                END IF;
                IF L_ADD_CHAR1 IS NOT NULL THEN --RELATED_TABLE WITH INDEX EXIST
                  L_COMMENT := 'CASE WHEN NVL('||R_TAB_COL.COLUMN_NAME||',0)=0 THEN NULL WHEN (select max('||R_TAB_COL.FK_COLUMN||') from '||
                               L_TAB_OWNER||'.'||R_TAB_COL.FK_TABLE||' where '||R_TAB_COL.FK_COLUMN||'=o.'||R_TAB_COL.COLUMN_NAME||') IS NULL THEN 1 END';
                  DYN_STMT0 := DYN_STMT0||'COUNT('||L_COMMENT||') C'||L_COUNT_OTR||'_OTHER,'||CHR(10);
                  L_ADD_CHAR0 := 'Cross-WID check : '||R_TAB_COL.FK_TABLE||'.'||R_TAB_COL.FK_COLUMN;
                  LOG_MSG(R_TAB_COL.RESULT_TYPE, L_TAB_NAME, R_TAB_COL.COLUMN_NAME, '#', L_ADD_CHAR0, L_COMMENT);
                  L_COMMENT := 'PROCESS';
                ELSE
                  DYN_STMT0 := DYN_STMT0||'0 C'||L_COUNT_OTR||'_OTHER,'||CHR(10);
                  --Checking if FK column present in FK table
                  L_ADD_CHAR1 := CASE WHEN IS_SQL_NAME(R_TAB_COL.FK_TABLE) AND IS_SQL_NAME(R_TAB_COL.FK_COLUMN)
                                      THEN COL_CHECK(R_TAB_COL.FK_TABLE, '^'||R_TAB_COL.FK_COLUMN||'$', L_TAB_OWNER) END;
                  IF R_TAB_COL.FK_TABLE IS NULL THEN
                    L_ADD_CHAR0 := 'Cross-WID skip : <blank>';
                    LOG_MSG(R_TAB_COL.RESULT_TYPE, L_TAB_NAME, R_TAB_COL.COLUMN_NAME, '#', L_ADD_CHAR0, '');
                    L_COMMENT := 'SKIP-NOVALUE';
                  ELSIF L_ADD_CHAR1 IS NULL THEN
                    L_ADD_CHAR0 := 'Cross-WID skip : <invalid> '||R_TAB_COL.FK_TABLE||'.'||R_TAB_COL.FK_COLUMN;
                    L_COMMENT := 'SELECT * FROM USER_TAB_COLUMNS WHERE TABLE_NAME='''||R_TAB_COL.FK_TABLE||''' AND COLUMN_NAME='''||R_TAB_COL.FK_COLUMN||'''';
                    LOG_MSG(R_TAB_COL.RESULT_TYPE, L_TAB_NAME, R_TAB_COL.COLUMN_NAME, '#', L_ADD_CHAR0, L_COMMENT);
                    L_COMMENT := 'SKIP-INVALID';
                  ELSE
                    L_ADD_CHAR0 := 'Cross-WID skip : <no-index> '||R_TAB_COL.FK_TABLE||'.'||R_TAB_COL.FK_COLUMN;
                    L_COMMENT := 'CASE WHEN NVL('||R_TAB_COL.COLUMN_NAME||',0)=0 THEN NULL WHEN (select max('||R_TAB_COL.FK_COLUMN||') from '||
                               L_TAB_OWNER||'.'||R_TAB_COL.FK_TABLE||' where '||R_TAB_COL.FK_COLUMN||'=o.'||R_TAB_COL.COLUMN_NAME||') IS NULL THEN 1 END';
                    LOG_MSG(R_TAB_COL.RESULT_TYPE, L_TAB_NAME, R_TAB_COL.COLUMN_NAME, '#', L_ADD_CHAR0, L_COMMENT);
                    L_COMMENT := 'SKIP-NO-INDEX';
                  END IF;
                END IF;
              END IF;
              DYN_STMT1 := DYN_STMT1||'INSERT INTO X_DWS_RESULT VALUES('||L_RUN_ID||','''||R_TAB_COL.RESULT_TYPE||''','''||L_TAB_NAME||
                           ''','''||R_TAB_COL.COLUMN_NAME||''',R1.DATASOURCE_NUM_ID,'''||L_COMMENT||''',R1.COUNT_ALL,0,R1.C'||L_COUNT_OTR||
                           '_OTHER,R1.C'||L_COUNT_OTR||'_NULL, R1.C'||L_COUNT_OTR||'_ZERO);'||CHR(10);
            END IF;
          END LOOP;
          L_STATEMENT := 50;
          --build dynamic statement for all columns at a time
          IF L_COUNT_OTR = 0 AND C_DATASRC_NUM IS NOT NULL THEN
            DYN_STMT1 := 'DECLARE'||CHR(10)||'CURSOR C1 IS'||CHR(10)||'SELECT /*+ PARALLEL (4) */ DATASOURCE_NUM_ID, COUNT(1) COUNT_ALL FROM '||L_TAB_OWNER||'.'||L_TAB_NAME||' O '||
                         CASE WHEN C_ROW_WID='ROW_WID' THEN 'WHERE ROW_WID<>0 ' END||'GROUP BY DATASOURCE_NUM_ID;'||CHR(10)||
                         'BEGIN'||CHR(10)||'FOR R1 IN C1 LOOP'||CHR(10)||'INSERT INTO X_DWS_RESULT VALUES('||L_RUN_ID||',''WID_CHECK'','''||L_TAB_NAME||
                           ''',''#NA'',R1.DATASOURCE_NUM_ID,''SKIPPED'',R1.COUNT_ALL,0,0,0,0);'||CHR(10)||'END LOOP;'||CHR(10)||'COMMIT;'||CHR(10)||'END;';
            L_COUNT_OTR := 1;
          ELSIF L_COUNT_OTR > 0 THEN
            DYN_STMT1 := 'DECLARE'||CHR(10)||'CURSOR C1 IS'||CHR(10)||'SELECT /*+ PARALLEL (4) */'||CHR(10)||DYN_STMT0||CASE WHEN C_DATASRC_NUM IS NULL THEN '''NA'' '
                         ELSE 'NVL(TO_CHAR(DATASOURCE_NUM_ID), ''NULL'')' END||' DATASOURCE_NUM_ID, COUNT(1) COUNT_ALL FROM '||L_TAB_OWNER||'.'||L_TAB_NAME||' O '||CASE WHEN
                         C_ROW_WID='ROW_WID' THEN 'WHERE ROW_WID<>0 'END||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN 'GROUP BY DATASOURCE_NUM_ID' END
                         ||';'||CHR(10)||'BEGIN'||CHR(10)||'FOR R1 IN C1 LOOP'||CHR(10)||DYN_STMT1||'END LOOP;'||CHR(10)||'COMMIT;'||CHR(10)||'END;';
          END IF;
          IF L_COUNT_OTR > 0 THEN
            --execute the PL/SQL block
            BEGIN
              LOG_MSG('#SQL#', L_TAB_NAME, 'QUERY', '#', 'SQL', DYN_STMT1);
              EXECUTE IMMEDIATE DYN_STMT1;
            EXCEPTION
              WHEN OTHERS THEN
                LOG_MSG('#EXCEPTION', L_TAB_NAME, 'WID_CHECK', 'NA', SUBSTR(SQLERRM,1,400), DYN_STMT1);
            END;
          END IF;
          L_STATEMENT := 55;
          UPDATE_STATUS(R_TAB.PERCENT*0.40, 'Running for :MSG: seconds', L_THREADID||':'||L_TAB_NAME||'-'||L_STATEMENT); --45% Completed
          --loop through dynamic results to log the messages
          FOR R_RESULTS IN C_RESULTS(L_TAB_NAME)
          LOOP
            L_STATEMENT := 60;
            L_COMMENT := '';
            --invalid %
            L_INVALID := ROUND((R_RESULTS.COUNT_ZERO+R_RESULTS.COUNT_NULL+R_RESULTS.COUNT_OTHER)/R_RESULTS.COUNT_ALL,3)*100;
            IF R_RESULTS.RESULT_TYPE = 'ETL_CHECK' THEN
              L_ADD_CHAR0 := RTRIM(CASE WHEN R_RESULTS.COUNT_NULL>0 THEN 'Null # = '||R_RESULTS.COUNT_NULL||' | ' END||
                             CASE WHEN R_RESULTS.COUNT_ZERO>0 THEN 'Zero # = '||R_RESULTS.COUNT_ZERO||' | ' END||
                             CASE WHEN R_RESULTS.COUNT_OTHER>0 THEN 'Other invalid # = '||R_RESULTS.COUNT_OTHER||' | ' END,'| ');
              IF L_ADD_CHAR0 IS NOT NULL THEN
                --This will never happen asW_PARAM_G is removed in ODI
                IF R_RESULTS.COUNT_OTHER>0 THEN
                  L_COMMENT := 'SELECT * FROM '||L_TAB_NAME||' o WHERE '||
                               CASE WHEN R_RESULTS.DATASOURCE_NUM_ID<>'NA' THEN 'DATASOURCE_NUM_ID='||R_RESULTS.DATASOURCE_NUM_ID||' AND ' END||
                               R_RESULTS.ACTION||' IS NOT NULL';
                END IF;
                LOG_MSG(R_RESULTS.RESULT_TYPE, L_TAB_NAME, R_RESULTS.COLUMN_NAME, R_RESULTS.DATASOURCE_NUM_ID, L_ADD_CHAR0, L_COMMENT);
                L_ADD_CHAR0 := 'FAILED';
              ELSE
                L_ADD_CHAR0 := 'PASSED';
              END IF;
            ELSIF R_RESULTS.RESULT_TYPE = 'WID_CHECK' THEN
              L_ADD_CHAR0 := RTRIM(CASE WHEN R_RESULTS.COUNT_NULL>0 THEN 'Null # = '||R_RESULTS.COUNT_NULL||' | ' END||
                             CASE WHEN R_RESULTS.COUNT_ZERO>0 THEN 'Zero # = '||R_RESULTS.COUNT_ZERO||' | ' END||
                             CASE WHEN R_RESULTS.COUNT_OTHER>0 THEN 'Invalid WID # = '||R_RESULTS.COUNT_OTHER||' | ' END||
                             R_RESULTS.MESSAGE,'| ');
              IF R_RESULTS.STATUS IN ('PROCESS', 'SKIP-NO-INDEX') THEN
                L_COMMENT := 'SELECT * FROM '||L_TAB_NAME||' o WHERE '||
                             CASE WHEN R_RESULTS.DATASOURCE_NUM_ID<>'NA' THEN 'DATASOURCE_NUM_ID='||R_RESULTS.DATASOURCE_NUM_ID||' AND ' END||
                             R_RESULTS.ACTION||' IS NOT NULL';
              ELSIF R_RESULTS.STATUS IN ('SKIP-INVALID') THEN
                L_COMMENT := R_RESULTS.ACTION;
              END IF;
              LOG_MSG(R_RESULTS.RESULT_TYPE, L_TAB_NAME, R_RESULTS.COLUMN_NAME, R_RESULTS.DATASOURCE_NUM_ID, L_ADD_CHAR0, L_COMMENT);
              L_ADD_CHAR0 := 'FAILED';
              IF R_RESULTS.COUNT_NULL=0 AND R_RESULTS.COUNT_OTHER=0 THEN
                L_ADD_CHAR0 := 'PASSED';
                IF R_RESULTS.COUNT_ZERO > 0 THEN
                  L_ADD_CHAR0 := 'WARNING';
                END IF;
              END IF;
              IF R_RESULTS.STATUS IN ('SKIP-INVALID','SKIP-NO-INDEX','SKIP-NOVALUE') AND L_ROW_WID_SCAN = 1 THEN
                IF L_ADD_CHAR0 = 'PASSED' THEN
                  L_ADD_CHAR0 := 'SKIPPED';
                END IF;
              END IF;
            ELSIF R_RESULTS.RESULT_TYPE = 'EXCHG_RATE_CHECK' THEN
              L_ADD_CHAR0 := RTRIM(CASE WHEN R_RESULTS.COUNT_NULL>0 THEN 'Null # = '||R_RESULTS.COUNT_NULL||' | ' END||
                             CASE WHEN R_RESULTS.COUNT_ZERO>0 THEN 'Zero # = '||R_RESULTS.COUNT_ZERO||' | ' END||
                             CASE WHEN R_RESULTS.COUNT_OTHER>0 THEN 'Invalid Rates # = '||R_RESULTS.COUNT_OTHER||' | ' END,'| ');
              IF L_ADD_CHAR0 IS NOT NULL THEN
                IF R_RESULTS.COUNT_OTHER>0 THEN
                  L_COMMENT := 'SELECT * FROM '||L_TAB_NAME||' WHERE '||
                               CASE WHEN R_RESULTS.DATASOURCE_NUM_ID<>'NA' THEN 'DATASOURCE_NUM_ID='||R_RESULTS.DATASOURCE_NUM_ID||' AND ' END||
                               R_RESULTS.ACTION||' IS NOT NULL';
                END IF;
                LOG_MSG(R_RESULTS.RESULT_TYPE, L_TAB_NAME, R_RESULTS.COLUMN_NAME, R_RESULTS.DATASOURCE_NUM_ID, L_ADD_CHAR0, L_COMMENT);
                L_ADD_CHAR0 := 'WARNING';
              ELSE
                L_ADD_CHAR0 := 'PASSED';
              END IF;
              IF R_RESULTS.STATUS = 'SKIP-INVALID' AND L_EXCH_RATE_SCAN = 1 THEN
                LOG_MSG(R_RESULTS.RESULT_TYPE, L_TAB_NAME, R_RESULTS.COLUMN_NAME, R_RESULTS.DATASOURCE_NUM_ID, 'Invalid Rates Skip (Metadata Failure)');
              END IF;
            END IF;
            L_STATEMENT := 65;
            --update invalid % and status
            UPDATE X_DWS_RESULT
            SET INVALID_PERCENT = L_INVALID,
                STATUS = L_ADD_CHAR0
            WHERE TABLE_NAME = R_RESULTS.TABLE_NAME
            AND COLUMN_NAME = R_RESULTS.COLUMN_NAME
            AND RESULT_TYPE = R_RESULTS.RESULT_TYPE
            AND NVL(DATASOURCE_NUM_ID,-12345) = NVL(R_RESULTS.DATASOURCE_NUM_ID,-12345)
            AND RUN_ID = L_RUN_ID;
          END LOOP;
          --Delete Action after logging
          DELETE FROM X_DWS_MSG WHERE DATASOURCE_NUM_ID = '#' AND TABLE_NAME = L_TAB_NAME;
          L_STATEMENT := 70;
          UPDATE_STATUS(R_TAB.PERCENT*0.05, 'Running for :MSG: seconds', L_THREADID||':'||L_TAB_NAME||'-'||L_STATEMENT); --50% Completed
          --INTEGRATION_CHECK query build
          L_INVALID := 0;
          L_UNQ_FLG := 0;
          L_EXTRA_FLG := 0;
          C_STDCOLUMN := '';
          C_INDCOLUMN := '';
          L_COMMENT   := '';
          L_ADD_CHAR0 := '';
          L_ADD_CHAR1 := '';
          DYN_STMT0 := 'SELECT COUNT(*) C_ALL, ';
          L_STATEMENT := 75;
          IF R_TAB.INTEGRATION_CHECK = 'Y' AND C_INTEGRATION IS NOT NULL THEN
            C_STDCOLUMN := C_INTEGRATION||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN ',DATASOURCE_NUM_ID' END||
                           CASE WHEN C_EFF_FM_DT IS NOT NULL THEN ','||C_EFF_FM_DT END;
            FOR R_UNQ_IND IN C_UNQ_IND(L_TAB_NAME, 'INTEGRATION_ID', L_TAB_OWNER) LOOP
              L_UNQ_FLG := L_UNQ_FLG + 1;
              IF (R_UNQ_IND.UNIQUE_NULL > 0 AND REGEXP_INSTR(R_UNQ_IND.NULLABLE, '(^|,)INTEGRATION_ID($|,)') > 0) OR R_UNQ_IND.UNIQUE_NULL = 0 THEN
                L_INVALID := 1;
              END IF;
              C_INDCOLUMN := R_UNQ_IND.COLUMN_NAME; --All columns with end comma (,)
              L_COMMENT   := R_UNQ_IND.INDEX_NAME;
              L_ADD_CHAR1 := R_UNQ_IND.NULLABLE; --Nullable without end comma (,)
            END LOOP;
            --no/multiple unique key
            IF L_UNQ_FLG > 1 THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'Multiple unique key - verifying '||L_COMMENT||'['||RTRIM(C_INDCOLUMN,',')||']');--smks
              L_UNQ_FLG := 1;
            ELSIF L_UNQ_FLG = 0 THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'No unique key on INTEGRATION_ID');
            END IF;
            --INTEGRATION_ID not nullable
            IF L_INVALID = 1 THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', L_COMMENT||'-Make INTEGRATION_ID not nullable');
            ELSIF L_INVALID = 0 AND L_UNQ_FLG = 1 THEN
              --LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'Unique Key is perfect');
              NULL;
            END IF;
            --ROW_WID present in Unique Key
            IF REGEXP_INSTR(C_INDCOLUMN, '(^|,)ROW_WID,') > 0 THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', L_COMMENT||'-ROW_WID not required in unique key');
              C_INDCOLUMN := REGEXP_REPLACE(C_INDCOLUMN, '(^|,)ROW_WID,',',');
              L_UNQ_FLG := L_UNQ_FLG*-1; --reset uniqueness
            END IF;
            --ETL_PROC_WID present in Unique Key
            IF REGEXP_INSTR(C_INDCOLUMN, '(^|,)ETL_PROC_WID,') > 0 THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', L_COMMENT||'-ETL_PROC_WID not required in unique key');
              C_INDCOLUMN := REGEXP_REPLACE(C_INDCOLUMN, '(^|,)ETL_PROC_WID,',',');
              L_UNQ_FLG := ABS(L_UNQ_FLG)*-1; --reset uniqueness
            END IF;
            --Checking Missing Standard/Extra Columns in unique key
            L_ADD_CHAR0 := '';
            L_ADD_CHAR1 := REGEXP_REPLACE(C_INDCOLUMN, '(^|,)INTEGRATION_ID,',',');
            IF REGEXP_INSTR(C_INDCOLUMN, '(^|,)DATASOURCE_NUM_ID,') = 0 THEN
              C_INDCOLUMN := C_INDCOLUMN||'DATASOURCE_NUM_ID,';
              L_ADD_CHAR0 := 'DATASOURCE_NUM_ID,';
            ELSE
              L_ADD_CHAR1 := REGEXP_REPLACE(L_ADD_CHAR1, '(^|,)DATASOURCE_NUM_ID,',',');
            END IF;
            IF REGEXP_INSTR(C_INDCOLUMN, '(^|,)'||C_EFF_FM_DT||',') = 0 AND C_EFF_FM_DT IS NOT NULL THEN
              C_INDCOLUMN := C_INDCOLUMN||C_EFF_FM_DT||',';
              L_ADD_CHAR0 := L_ADD_CHAR0||C_EFF_FM_DT||',';
            ELSE
              L_ADD_CHAR1 := REGEXP_REPLACE(L_ADD_CHAR1, '(^|,)'||C_EFF_FM_DT||',',',');
            END IF;
            L_ADD_CHAR0 := LTRIM(RTRIM(L_ADD_CHAR0,','),','); --Missing Index Columns
            L_ADD_CHAR1 := LTRIM(RTRIM(L_ADD_CHAR1,','),','); --Additional Index Columns
            L_EXTRA_FLG := CASE WHEN L_ADD_CHAR1 IS NOT NULL THEN 1 ELSE 0 END;
            IF L_ADD_CHAR0 IS NOT NULL THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', L_COMMENT||'-Missing index columns: '||L_ADD_CHAR0);
            END IF;
            IF L_ADD_CHAR1 IS NOT NULL THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, '#METADATA#', 'NA', L_COMMENT||'-Additional index columns: '||L_ADD_CHAR1);
            END IF;
            --C_INDCOLUMN contains index columns + missing standards
            --C_STDCOLUMN contains standard columns
            C_INDCOLUMN := RTRIM(NVL(C_INDCOLUMN, C_STDCOLUMN), ',');
            --L_UNQ_FLG will be : 1 if unique index is present : -1 if ROW_WID, ETL_PROC_WID is present in Unique key : 0 if no Unique Key
            --L_INVALID will be : 1 if INTEGRATION_ID is nullable in unique key
            L_STD_COL := 0;
            L_IND_COL := 0;
            IF L_UNQ_FLG = 1 THEN
              IF L_ADD_CHAR1 IS NULL THEN 
                L_STD_COL := 1; --No Additional Columns
              END IF;
              L_IND_COL := 1; --Unique Index Present
            END IF;
            L_ADD_CHAR0 := REPLACE(C_STDCOLUMN, ',', '||''|''||');
            L_ADD_CHAR1 := REPLACE(C_INDCOLUMN, ',', '||''|''||');
            IF L_DUP_FLG = 1 THEN
              DYN_STMT0 := DYN_STMT0||CASE WHEN L_STD_COL=1 THEN 'NULL' ELSE 'COUNT(DISTINCT '||L_ADD_CHAR0||')' END||' C_STD, '||CASE WHEN
                           L_UNQ_FLG=0 THEN '-1' WHEN L_IND_COL=1 THEN 'NULL' ELSE 'COUNT(DISTINCT '||L_ADD_CHAR1||')' END||' C_IND, ';
            ELSIF L_COUNT_SCD = 1 THEN
              DYN_STMT0 := DYN_STMT0||CASE WHEN L_STD_COL=1 THEN 'NULL' ELSE 'COUNT(DISTINCT '||L_ADD_CHAR0||')' END||' C_STD, 0 C_IND, ';
            ELSE
              DYN_STMT0 := DYN_STMT0||'0 C_STD, 0 C_IND, ';              
            END IF;
          ELSE
            DYN_STMT0 := DYN_STMT0||'NULL C_STD, NULL C_IND, ';
          END IF;
          L_STATEMENT := 80;
          --SCDII query build
          IF L_COUNT_SCD = 1 AND C_INTEGRATION IS NOT NULL THEN
            DYN_STMT0 := DYN_STMT0||'COUNT(DISTINCT INTEGRATION_ID'||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN '||''|''||DATASOURCE_NUM_ID' END||') C_SCD, ';
          ELSE
            DYN_STMT0 := DYN_STMT0||'NULL C_SCD, ';
          END IF;
          L_STATEMENT := 85;
          --ROW_WID query build
          IF R_TAB.ROW_WID_CHECK = 'Y' AND C_ROW_WID IS NOT NULL THEN
            L_PRM_FLG := 0;
            FOR R_UNQ_IND IN C_UNQ_IND(L_TAB_NAME, 'ROW_WID', L_TAB_OWNER)
            LOOP
              L_COMMENT := R_UNQ_IND.INDEX_NAME;
              IF RTRIM(R_UNQ_IND.COLUMN_NAME,',') = 'ROW_WID' THEN
                L_PRM_FLG := 1;
                IF RTRIM(R_UNQ_IND.NULLABLE,',') IS NULL THEN
                  L_PRM_FLG := 2;
                END IF;
              END IF;
            END LOOP;
            --L_PRM_FLG on ROW_WID : 2 if Primary Key : 1 if only UNIQUE and NULLABLE : 0 if no Key is present
            IF L_PRM_FLG = 1 THEN
              LOG_MSG('ROW_WID_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'ROW_WID is nullable');
            ELSIF L_PRM_FLG = 0 THEN
              LOG_MSG('ROW_WID_CHECK', L_TAB_NAME, '#METADATA#', 'NA', 'No unique index on ROW_WID');
            END IF;
            DYN_STMT0 := DYN_STMT0||'COUNT(DECODE(ROW_WID, 0, 1, NULL)) R_ZERO, ';
          ELSE
            DYN_STMT0 := DYN_STMT0||' NULL R_ZERO, ';
          END IF;
          L_STATEMENT := 90;
          --DATASOURCE INVALID query build
          IF C_DATASRC_NUM IS NOT NULL THEN
            DYN_STMT0 := DYN_STMT0||'COUNT(CASE WHEN NVL(DATASOURCE_NUM_ID,-1) < 0 THEN 1 ELSE NULL END) DS_INV FROM '||L_TAB_OWNER||'.'||L_TAB_NAME;
          ELSE
            DYN_STMT0 := DYN_STMT0||'NULL DS_INV FROM '||L_TAB_OWNER||'.'||L_TAB_NAME;
          END IF;
          L_STATEMENT := 95;
          --EXECUTE the Dynamic Query
          BEGIN
            --L_COUNT_ALL - Total #
            --L_STD_COL      - Count of Distinct Standard Values
            --L_IND_COL      - Count of Distinct Index Values
            --L_COUNT_SCD    - Count of Distinct INTEGRATION_ID, DATASOURCE_NUM_ID Values
            --L_ROW_ZERO     - Count of Unspecified 0 ROW_WID
            --L_COUNT_OTR    - Count of NULL DATASOURCE_NUM_ID
            EXECUTE IMMEDIATE DYN_STMT0 INTO L_COUNT_ALL, L_STD_COL, L_IND_COL, L_COUNT_SCD, L_ROW_ZERO, L_COUNT_OTR;
          EXCEPTION
            WHEN OTHERS THEN
              LOG_MSG('#EXCEPTION', L_TAB_NAME, 'INTEGRATION_CHECK', 'NA', SUBSTR(SQLERRM,1,400), DYN_STMT0);
          END;
          --update the actual count by subtracting from count_all
          IF L_STD_COL <> -1 THEN
            L_STD_COL  := L_COUNT_ALL - NVL(L_STD_COL,L_COUNT_ALL) ;
          END IF;
          IF L_IND_COL <> -1 THEN
            L_IND_COL  := L_COUNT_ALL - NVL(L_IND_COL, L_COUNT_ALL);
          END IF;
          IF L_COUNT_SCD <> -1 THEN
            IF L_STD_COL > 0 THEN
              L_COUNT_SCD := -1;
            ELSE --do only scd check now
              L_COUNT_SCD := L_COUNT_ALL - NVL(L_COUNT_SCD, L_COUNT_ALL);
            END IF;
          END IF;
          L_STATEMENT := 100;
          UPDATE_STATUS(R_TAB.PERCENT*0.25, 'Running for :MSG: seconds', L_THREADID||':'||L_TAB_NAME||'-'||L_STATEMENT); --75% Completed
          --
          --ROW_WID CHECK
          --
          IF R_TAB.ROW_WID_CHECK = 'Y' AND C_ROW_WID IS NOT NULL THEN
            IF L_ROW_ZERO = 0 AND REGEXP_LIKE(L_TAB_NAME, '_D$') THEN
              LOG_MSG('ROW_WID_CHECK', L_TAB_NAME, 'ROW_WID', 'NA', 'No unspecified row_wid');
              L_COMMENT := 'FAILED';
            ELSIF L_ROW_ZERO > 1 THEN
              LOG_MSG('ROW_WID_CHECK', L_TAB_NAME, 'ROW_WID', 'NA', 'Multiple unspecified row_wid');
              L_COMMENT := 'FAILED';
            ELSE
              L_COMMENT := 'PASSED';
              L_ROW_ZERO := 0;
            END IF;
            LOG_DATA('ROW_WID_CHECK', L_TAB_NAME, 'ROW_WID', 'NA', L_COMMENT, L_COUNT_ALL, 0, 0, 0, L_ROW_ZERO);
          END IF;
          --insert dummy #NA to denote dummy count
          IF C_ROW_WID IS NULL THEN
            LOG_DATA('ROW_WID_CHECK', L_TAB_NAME, '#NA', 'NA', 'PASSED', L_COUNT_ALL, 0, 0, 0, 0);
          END IF;
          L_STATEMENT := 105;
          --
          --DATASOURCE INVALID CHECK
          --
          IF L_COUNT_OTR > 0 THEN
            L_COMMENT := 'SELECT * FROM '||L_TAB_NAME||' WHERE NVL(DATASOURCE_NUM_ID,-1) < 0';
            LOG_MSG('DATASOURCE_CHECK', L_TAB_NAME, C_DATASRC_NUM, 'NA', 'Invalid datasource # = '||L_COUNT_OTR, L_COMMENT);
            L_INVALID := ROUND(L_COUNT_OTR/L_COUNT_ALL,3)*100;
            LOG_DATA('DATASOURCE_CHECK', L_TAB_NAME, C_DATASRC_NUM, 'NA', 'FAILED', L_COUNT_ALL, L_INVALID, L_COUNT_OTR, 0, 0);
          END IF;
          L_STATEMENT := 110;
          L_COUNT_OTR := NULL;
          --
          --INTEGRATION_CHCEK
          --
          IF R_TAB.INTEGRATION_CHECK = 'Y' AND C_INTEGRATION IS NOT NULL AND L_DUP_FLG = 1 THEN
            IF L_IND_COL = 0 THEN
              IF L_STD_COL = 0 AND L_EXTRA_FLG = 1 THEN
                LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'Unnecessary additional index columns');
              ELSIF L_STD_COL > 0 THEN
                LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'Verify additional index columns');
              END IF;
              L_COUNT_OTR := L_IND_COL;
            ELSIF L_IND_COL = -1 THEN
              IF L_STD_COL = 0 THEN
                L_COMMENT := 'CREATE INDEX '||L_TAB_NAME||'_PK1 ON '||L_TAB_NAME||' ('||C_INDCOLUMN||')';
                LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'No Unique key', L_COMMENT);
              ELSIF L_STD_COL > 0 THEN
                LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'Duplicate # = '||L_STD_COL);
                LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'No Unique key');
              END IF;
              L_COUNT_OTR := L_STD_COL;
            ELSIF L_IND_COL > 0 THEN
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'Duplicate # = '||L_IND_COL);
              LOG_MSG('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'Unique index having wrong columns');
              L_COUNT_OTR := L_IND_COL;
            END IF;
            L_INVALID := ROUND(L_COUNT_OTR/L_COUNT_ALL,3)*100;
            IF L_COUNT_OTR > 0 THEN
              LOG_DATA('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'FAILED', L_COUNT_ALL, L_INVALID, L_COUNT_OTR, 0, 0);
            ELSE
              LOG_DATA('INTEGRATION_CHECK', L_TAB_NAME, C_INDCOLUMN, 'NA', 'PASSED', L_COUNT_ALL, L_INVALID, 0, 0, 0);
            END IF;
          END IF;
          L_STATEMENT := 115;
          UPDATE_STATUS(R_TAB.PERCENT*0.05, 'Running for :MSG: seconds', L_THREADID||':'||L_TAB_NAME||'-'||L_STATEMENT); --80% Completed
          --
          --SCDII_CHECK
          --
          IF R_TAB.SCDII_CHECK='Y' AND C_CURR_FLAG IS NOT NULL THEN
            L_STATEMENT := 120;
            C_STDCOLUMN := C_CURR_FLAG||','||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||C_INTEGRATION||','||C_EFF_FM_DT||','||C_EFF_TO_DT;
            IF L_COUNT_SCD = -1 THEN
              L_INVALID := ROUND(L_STD_COL/L_COUNT_ALL,3)*100;
              LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', 'Integration Duplicate # = '||L_STD_COL);
              LOG_DATA('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', 'FAILED', L_COUNT_ALL, L_INVALID, L_STD_COL, 0, 0);
            ELSIF L_COUNT_SCD = 0 THEN
              --LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', 'No SCD Type II records found');--smks
              LOG_DATA('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', 'PASSED', L_COUNT_ALL, 0, 0, 0, 0);
            ELSIF L_COUNT_SCD > 0 THEN
              C_INDCOLUMN := CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||'INTEGRATION_ID';
              DYN_STMT0 := 'SELECT '||C_CURR_FLAG||' CURR_FLG,'||C_INDCOLUMN||','||C_EFF_FM_DT||' EFF_FM_DT,'||C_EFF_TO_DT||' EFF_TO_DT,'||
                           'LEAD('||C_CURR_FLAG||') OVER(PARTITION BY '||C_INDCOLUMN||' ORDER BY '||C_EFF_FM_DT||','||C_EFF_TO_DT||') LD_CR_FLG,'||
                           'LAG('||C_EFF_TO_DT||') OVER(PARTITION BY '||C_INDCOLUMN||' ORDER BY '||C_EFF_FM_DT||','||C_EFF_TO_DT||') LAG_TO_DT '||
                           'FROM '||L_TAB_OWNER||'.'||L_TAB_NAME||' O WHERE '||CASE WHEN C_ROW_WID='ROW_WID' THEN 'ROW_WID<>0 ' ELSE '1=1 ' END||
                           'AND EXISTS (SELECT 1 FROM '||L_TAB_OWNER||'.'||L_TAB_NAME||' WHERE ROWID<>O.ROWID AND INTEGRATION_ID=O.INTEGRATION_ID '||
                            CASE WHEN C_DATASRC_NUM IS NOT NULL THEN ' AND DATASOURCE_NUM_ID=O.DATASOURCE_NUM_ID' END||')';
              DYN_STMT1 := 'SELECT COUNT(1),COUNT(NULLIF(BITAND(FLG,1),0)),COUNT(NULLIF(BITAND(FLG,2),0)),COUNT(NULLIF(BITAND(FLG,4),0)),COUNT(NULLIF(BITAND(FLG,8),0)),COUNT(NULLIF(BITAND(FLG,16),0)),COUNT(NULLIF(BITAND(FLG,32),0))'||
                      'FROM (SELECT CASE WHEN EFF_FM_DT >= EFF_TO_DT THEN 1 ELSE 0 END+CASE WHEN CURR_FLG NOT IN (''N'',''Y'') THEN 2 ELSE 0 END+'||
                     'CASE WHEN EFF_FM_DT IS NULL THEN 4 ELSE 0 END+CASE WHEN LD_CR_FLG IS NULL AND CURR_FLG <> ''Y'' THEN 8 ELSE 0 END+'||
                     'CASE WHEN LD_CR_FLG IS NOT NULL AND CURR_FLG = ''Y'' THEN 16 ELSE 0 END+CASE WHEN EFF_FM_DT <> LAG_TO_DT THEN 32 ELSE 0 END FLG FROM '||
                     '('||DYN_STMT0||') WHERE CASE WHEN EFF_FM_DT >= EFF_TO_DT THEN 1 ELSE 0 END+CASE WHEN CURR_FLG NOT IN (''N'',''Y'') THEN 2 ELSE 0 END+'||
                     'CASE WHEN EFF_FM_DT IS NULL THEN 4 ELSE 0 END+CASE WHEN LD_CR_FLG IS NULL AND CURR_FLG <> ''Y'' THEN 8 ELSE 0 END+'||
                     'CASE WHEN LD_CR_FLG IS NOT NULL AND CURR_FLG = ''Y'' THEN 16 ELSE 0 END+CASE WHEN EFF_FM_DT <> LAG_TO_DT THEN 32 ELSE 0 END > 0)';
              L_STATEMENT := 125;
              --Open cursor with Exception block
              BEGIN
                EXECUTE IMMEDIATE DYN_STMT1 INTO L_COUNT_SCD, L_STD_COL, L_IND_COL, L_ROW_ZERO, L_COUNT_OTR, L_DYN_FLG, L_INVALID;
              EXCEPTION
                WHEN OTHERS THEN
                  LOG_MSG('#EXCEPTION', L_TAB_NAME, 'SCDII_CHECK', 'NA', SUBSTR(SQLERRM,1,400), DYN_STMT1);
              END;
              --Loop the cursor
              L_STATEMENT := 130;
              IF L_COUNT_SCD > 0 THEN
                L_STATEMENT := 135;
                IF L_STD_COL > 0 THEN
                  L_ADD_CHAR0 := 'EFF_FM_DT >= EFF_TO_DT';
                  L_ADD_CHAR1 := '''SCD from_date >= to_date''';
                  L_COMMENT := 'SELECT CASE WHEN '||L_ADD_CHAR0||' THEN '||L_ADD_CHAR1||' END ERROR_IND,'||
                               ' O.* FROM ('||DYN_STMT0||' AND ('||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||
                               'INTEGRATION_ID) IN ( SELECT '||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END ||C_INTEGRATION||
                               ' FROM ('||DYN_STMT0||') WHERE '||L_ADD_CHAR0||')) O ORDER BY 3,4,5,6';
                  LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', LTRIM(RTRIM(L_ADD_CHAR1,''''),'''')||' # = '||L_STD_COL, L_COMMENT);
                END IF;
                IF L_IND_COL > 0 THEN
                  L_ADD_CHAR0 := 'CURR_FLG NOT IN (''N'',''Y'')';
                  L_ADD_CHAR1 := '''SCD invalid current_flag''';
                  L_COMMENT := 'SELECT CASE WHEN '||L_ADD_CHAR0||' THEN '||L_ADD_CHAR1||' END ERROR_IND,'||
                               ' O.* FROM ('||DYN_STMT0||' AND ('||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||
                               'INTEGRATION_ID) IN ( SELECT '||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END ||C_INTEGRATION||
                               ' FROM ('||DYN_STMT0||') WHERE '||L_ADD_CHAR0||')) O ORDER BY 3,4,5,6';
                  LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', LTRIM(RTRIM(L_ADD_CHAR1,''''),'''')||' # = '||L_IND_COL, L_COMMENT);
                END IF;
                IF L_ROW_ZERO > 0 THEN
                  L_ADD_CHAR0 := 'EFF_FM_DT IS NULL';
                  L_ADD_CHAR1 := '''SCD null from_date''';
                  L_COMMENT := 'SELECT CASE WHEN '||L_ADD_CHAR0||' THEN '||L_ADD_CHAR1||' END ERROR_IND,'||
                               ' O.* FROM ('||DYN_STMT0||' AND ('||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||
                               'INTEGRATION_ID) IN ( SELECT '||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END ||C_INTEGRATION||
                               ' FROM ('||DYN_STMT0||') WHERE '||L_ADD_CHAR0||')) O ORDER BY 3,4,5,6';
                  LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', LTRIM(RTRIM(L_ADD_CHAR1,''''),'''')||' # = '||L_ROW_ZERO, L_COMMENT);
                END IF;
                IF L_COUNT_OTR > 0 THEN
                  L_ADD_CHAR0 := 'LD_CR_FLG IS NULL AND CURR_FLG <> ''Y''';
                  L_ADD_CHAR1 := '''SCD current_flag <> Y for latest record''';
                  L_COMMENT := 'SELECT CASE WHEN '||L_ADD_CHAR0||' THEN '||L_ADD_CHAR1||' END ERROR_IND,'||
                               ' O.* FROM ('||DYN_STMT0||' AND ('||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||
                               'INTEGRATION_ID) IN ( SELECT '||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END ||C_INTEGRATION||
                               ' FROM ('||DYN_STMT0||') WHERE '||L_ADD_CHAR0||')) O ORDER BY 3,4,5,6';
                  LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', LTRIM(RTRIM(L_ADD_CHAR1,''''),'''')||' # = '||L_COUNT_OTR, L_COMMENT);
                END IF;
                IF L_DYN_FLG > 0 THEN
                  L_ADD_CHAR0 := 'LD_CR_FLG IS NOT NULL AND CURR_FLG = ''Y''';
                  L_ADD_CHAR1 := '''SCD current_flag = Y for old records''';
                  L_COMMENT := 'SELECT CASE WHEN '||L_ADD_CHAR0||' THEN '||L_ADD_CHAR1||' END ERROR_IND,'||
                               ' O.* FROM ('||DYN_STMT0||' AND ('||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||
                               'INTEGRATION_ID) IN ( SELECT '||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END ||C_INTEGRATION||
                               ' FROM ('||DYN_STMT0||') WHERE '||L_ADD_CHAR0||')) O ORDER BY 3,4,5,6';
                  LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', LTRIM(RTRIM(L_ADD_CHAR1,''''),'''')||' # = '||L_DYN_FLG, L_COMMENT);
                END IF;
                IF L_INVALID > 0 THEN
                  L_ADD_CHAR0 := 'EFF_FM_DT <> LAG_TO_DT';
                  L_ADD_CHAR1 := '''SCD from_dt is not updated correctly''';
                  L_COMMENT := 'SELECT CASE WHEN '||L_ADD_CHAR0||' THEN '||L_ADD_CHAR1||' END ERROR_IND,'||
                               ' O.* FROM ('||DYN_STMT0||' AND ('||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END||
                               'INTEGRATION_ID) IN ( SELECT '||CASE WHEN C_DATASRC_NUM IS NOT NULL THEN C_DATASRC_NUM||',' END ||C_INTEGRATION||
                               ' FROM ('||DYN_STMT0||') WHERE '||L_ADD_CHAR0||')) O ORDER BY 3,4,5,6';
                  LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', LTRIM(RTRIM(L_ADD_CHAR1,''''),'''')||' # = '||L_INVALID, L_COMMENT);
                END IF;
                L_INVALID := ROUND(L_COUNT_SCD/L_COUNT_ALL,3)*100;
                LOG_DATA('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', 'FAILED', L_COUNT_ALL, L_INVALID, L_COUNT_SCD, 0, 0);
              ELSE
                LOG_DATA('SCDII_CHECK', L_TAB_NAME, C_STDCOLUMN, 'NA', 'PASSED', L_COUNT_ALL, 0, 0, 0, 0);
              END IF;
            ELSIF L_COUNT_SCD IS NULL THEN
              NULL;
              --LOG_MSG('SCDII_CHECK', L_TAB_NAME, C_CURR_FLAG, 'NA', 'Metadata check error');--smks
              --LOG_DATA('SCDII_CHECK', L_TAB_NAME, C_CURR_FLAG, 'NA', 'FAILED', L_COUNT_ALL, 0, 0, 0, 0);--smks
            END IF;
          END IF;
          L_STATEMENT := 140;
          UPDATE_STATUS(R_TAB.PERCENT*0.20, 'Running for :MSG: seconds', L_THREADID||':'||L_TAB_NAME||'-'||L_STATEMENT); --100% Completed
        END IF;
      EXCEPTION
        WHEN OTHERS THEN
          LOG_MSG('#EXCEPTION', L_TAB_NAME, 'EXCEPTION-'||L_STATEMENT, 'NA', SUBSTR(SQLERRM,1,400), dbms_utility.format_error_backtrace);
      END;
      L_STATEMENT := 145;
      --Mark Table as completed
      UPDATE_MODULE(L_TAB_NAME, L_THREADID||'-COMPLETE', L_THREADID||'-RUNNING', ROUND((SYSDATE-L_LOG_DATE)*24*60*60));
    END LOOP;
    L_STATEMENT := 150;
    --Mark entire thread as completed
    UPDATE_MODULE(NULL, '#'||L_THREADID||'-COMPLETE', L_THREADID||'-COMPLETE');
    --Check All Threads completed
    SELECT COUNT(*) INTO L_COUNT_OTR
    FROM X_DWS_MODULE
    WHERE (THREAD LIKE '%RUNNING' OR THREAD LIKE '%WAITING');
    IF L_COUNT_OTR = 0 THEN
      SELECT COUNT(*) 
      INTO L_COUNT_OTR
      FROM X_DWS_MSG 
      WHERE RUN_ID = L_RUN_ID
      AND RESULT_TYPE = '#EXCEPTION';
      IF L_COUNT_OTR = 0 THEN
        UPDATE_STATUS(100,'Job Finished succesfully in :MSG: seconds', L_THREADID||'-COMPLETE-'||L_STATEMENT, 2); --Success Status
      ELSE
        UPDATE_STATUS(0,'Job Finished with errors in :MSG: seconds', L_THREADID||'-COMPLETE-'||L_STATEMENT, 3); --Exception Status
      END IF;
    END IF;
  END IF;
EXCEPTION
  WHEN OTHERS THEN
    LOG_MSG('$EXCEPTION', 'THREAD-'||L_THREADID, 'EXCEPTION-'||L_TAB_NAME||'-'||L_STATEMENT, 'NA', SUBSTR(SQLERRM,1,400), dbms_utility.format_error_backtrace);
    UPDATE_STATUS(0, 'Job Critical Error for Thread-'||L_THREADID||' in :MSG: seconds', SUBSTR(SQLERRM,1,100), 3);
END;
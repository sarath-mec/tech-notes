DECLARE
  L_MAXTHREAD NUMBER := ?;
  L_RUN_ID    NUMBER := TO_NUMBER(?); --OLD RUN_ID/-OLD_RUN_ID
  L_SELECTED  VARCHAR2(1000) := ?; --'CRM,Common,Custom,Enterprise Asset Management,Financials,Human Resources,Manufacturing,Marketing,Others,Procurement and Spend,Projects,Supply Chain and Order Management,Service';
  L_COUNT     NUMBER;
  CURSOR C1 IS
    SELECT TABLE_NAME, PERCENT,
           DECODE(ROW_SET, 0, PROCESS_FLG,
                     ROW_NUMBER() OVER(PARTITION BY ROW_SET ORDER BY DBMS_RANDOM.VALUE)||'-WAITING') THREAD_ID
    FROM
      (SELECT TABLE_NAME, PROCESS_FLG,
              ROUND(NVL(SIZE_FACTOR*COUNT_FACTOR,0)*100/SUM(SIZE_FACTOR*COUNT_FACTOR) OVER(),6) PERCENT,
              DECODE(PROCESS_FLG,
                       'PROCESS', CEIL((ROW_NUMBER() OVER(PARTITION BY PROCESS_FLG ORDER BY SIZE_FACTOR DESC NULLS LAST))/L_MAXTHREAD),
                       0) ROW_SET
       FROM
         (SELECT M.TABLE_NAME, M.THREAD PROCESS_FLG,
                 SUM(S.AVG_ROW_LEN+1) SIZE_FACTOR,
                 (SELECT COUNT(1) FROM X_DWS_CHECK WHERE TABLE_NAME=M.TABLE_NAME) COUNT_FACTOR
          FROM ALL_TABLES S, X_DWS_MODULE M
          WHERE M.TABLE_NAME = S.TABLE_NAME (+)
          AND M.SCHEMA = S.OWNER (+)
          AND M.THREAD <> 'SKIPPED'
          GROUP BY M.TABLE_NAME, M.THREAD)
      );
BEGIN
  --Check the status of previous run
  SELECT STATUS INTO L_COUNT FROM X_DWS_STATUS;
  --Lock records
  UPDATE X_DWS_STATUS
  SET STATUS = -1,
      LOG_MSG = 'PRE-RUN',
      MAIN_MSG = 'Pre-Run Process'
  WHERE STATUS IN (0,3);
  COMMIT;
  IF L_COUNT = 0 OR L_RUN_ID < 0 THEN
    --
    --Forced Refresh of data
    --
    IF L_RUN_ID < 0 THEN
      L_RUN_ID := ABS(L_RUN_ID);
      DELETE FROM X_DWS_RESULT
      WHERE RUN_ID = L_RUN_ID;
      DELETE FROM X_DWS_MSG
      WHERE RUN_ID = L_RUN_ID;
      DELETE FROM X_DWS_RUN
      WHERE RUN_ID = L_RUN_ID;
    END IF;
    --
    --Update Tables for Thread
    --
    UPDATE X_DWS_MODULE M
    SET THREAD = 'PROCESS',
        PERCENTAGE = '0',
        TIME_TAKEN = NULL;
    --
    --Update non-selected modules as skipped
    --
    UPDATE X_DWS_MODULE M
    SET THREAD = 'SKIPPED',
        PERCENTAGE = '0',
        TIME_TAKEN = NULL
    WHERE (NOT REGEXP_LIKE(L_SELECTED||',', M.MODULE||',') OR
           NOT EXISTS (SELECT 1 FROM X_DWS_CHECK
                       WHERE TABLE_NAME = M.TABLE_NAME
                       AND SCAN_FLAG = 'Yes'));
    FOR R1 IN C1 LOOP
      UPDATE X_DWS_MODULE M
      SET THREAD = R1.THREAD_ID,
          PERCENTAGE = R1.PERCENT
      WHERE TABLE_NAME = R1.TABLE_NAME;
    END LOOP;
    --
    --Start Status for new run
    --
    L_RUN_ID := TO_CHAR(SYSDATE,'YYYYMMDDHH24MI');
    INSERT INTO X_DWS_MASTER
    SELECT '#RUN#', L_RUN_ID, SCAN_FLAG_BIT, MASTER_SCHEMA, NULL, NUM_THREADS, L_SELECTED
    FROM X_DWS_PARAM;
    --
    UPDATE X_DWS_STATUS
    SET STATUS = 1,
        LOG_MSG = 'START',
        MAIN_MSG = 'Starting Threads',
        PERCENT = 0,
        RUN_ID = L_RUN_ID,
        TIME_TAKEN = 0 -- No reset time for exception case
    WHERE STATUS = -1; --EXCEL_COMPLETE LOCKED RECORD
  --
  --EXCEPTION
  --
  ELSIF L_COUNT = 3 AND L_RUN_ID > 0 THEN
    --UPDATE EXCEPTION to PROCESS
    UPDATE X_DWS_MODULE
    SET THREAD = 'PROCESS'
    WHERE TABLE_NAME IN (SELECT TABLE_NAME
                         FROM X_DWS_MSG
                         WHERE RESULT_TYPE = '#EXCEPTION');
    --UPDATE #COMPLETE to COMPLETE
    UPDATE X_DWS_MODULE
    SET THREAD = LTRIM(THREAD,'#')
    WHERE THREAD LIKE '#%COMPLETE';
    --Update RUNNING to PROCESS
    UPDATE X_DWS_MODULE
    SET THREAD = 'PROCESS'
    WHERE THREAD LIKE '%RUNNING';
    --Update WAITING to PROCESS
    UPDATE X_DWS_MODULE
    SET THREAD = 'PROCESS'
    WHERE THREAD LIKE '%WAITING';
    --Delete any running data and put for re-run
    DELETE FROM X_DWS_RESULT
    WHERE RUN_ID = L_RUN_ID
    AND TABLE_NAME IN (SELECT TABLE_NAME
                       FROM X_DWS_MODULE
                       WHERE THREAD = 'PROCESS');
    DELETE FROM X_DWS_MSG
    WHERE RUN_ID = L_RUN_ID
    AND TABLE_NAME IN (SELECT TABLE_NAME
                       FROM X_DWS_MODULE
                       WHERE THREAD = 'PROCESS');
    --Update any Thread Exception to resume
    DELETE FROM X_DWS_MSG
    WHERE RUN_ID = L_RUN_ID
    AND RESULT_TYPE = '$EXCEPTION';
    --Update the rest with CONTINUE_FLAG
    FOR R1 IN C1 LOOP
      UPDATE X_DWS_MODULE M
      SET THREAD = R1.THREAD_ID
      WHERE TABLE_NAME = R1.TABLE_NAME;
    END LOOP;
    --
    --Restart Status
    --
    UPDATE X_DWS_STATUS
    SET STATUS = 1,
        LOG_MSG = 'RESUME',
        MAIN_MSG = 'Resuming Threads'
    WHERE STATUS = -1; --EXCEPTION LOCKED RECORD
  END IF;
  COMMIT;
END;
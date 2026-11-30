DECLARE
L_COUNT NUMBER;
BEGIN
  --Check the status of previous run
  SELECT STATUS INTO L_COUNT FROM X_DWS_STATUS;
  UPDATE X_DWS_STATUS
  SET STATUS = -1,
      LOG_MSG = 'UPLOAD',
      MAIN_MSG = 'Running Upload'
  WHERE STATUS = 0;
  IF L_COUNT = 0 THEN
    --Update Module
    UPDATE X_DWS_MODULE M
    SET MODULE = (SELECT PARAM FROM X_DWS_TMP
                  WHERE TABLE_NAME = M.TABLE_NAME
                  AND UPDATE_TYPE = 'MODULE')
    WHERE EXISTS (SELECT 1 FROM X_DWS_TMP
                WHERE TABLE_NAME = M.TABLE_NAME
                AND UPDATE_TYPE = 'MODULE');
    --Update Include/Exclude from WID as well as Table level
    UPDATE X_DWS_CHECK M
    SET SCAN_FLAG = (SELECT MIN(DECODE(PARAM, 'Yes', 'Yes', 'No', 'No', 'Yes'))
                     FROM X_DWS_TMP
                     WHERE TABLE_NAME = M.TABLE_NAME
                     AND NVL(COLUMN_NAME, M.COLUMN_NAME) = M.COLUMN_NAME
                     AND UPDATE_TYPE = 'SCAN')
    WHERE EXISTS (SELECT 1 FROM X_DWS_TMP
                  WHERE TABLE_NAME = M.TABLE_NAME
                  AND NVL(COLUMN_NAME, M.COLUMN_NAME) = M.COLUMN_NAME
                  AND UPDATE_TYPE = 'SCAN');
    --MERGE Table Owner
    MERGE INTO X_DWS_MASTER M
    USING (SELECT TABLE_NAME, PARAM FROM X_DWS_TMP
           WHERE UPDATE_TYPE = 'TABLE_OWNER') S
    ON (M.TABLE_NAME = S.TABLE_NAME AND M.RESULT_TYPE = '#OWNER#')
    WHEN MATCHED THEN
    UPDATE SET M.TABLE_OWNER = S.PARAM
    WHEN NOT MATCHED THEN
    INSERT (M.RESULT_TYPE, M.TABLE_NAME, M.COLUMN_NAME, M.TABLE_OWNER)
    VALUES ('#OWNER#',     S.TABLE_NAME, '@EMAIL',      S.PARAM);
    --Update FK table
    UPDATE X_DWS_WID M
    SET (FK_TAB_COL, FK_TABLE) = (SELECT DECODE(INSTR(PARAM,'.'),0,NULL,PARAM),
                                         DECODE(INSTR(PARAM,'.'),0,PARAM,SUBSTR(PARAM, 1, INSTR(PARAM,'.')-1))
                                  FROM X_DWS_TMP
                                  WHERE TABLE_NAME = M.TABLE_NAME
                                  AND COLUMN_NAME = M.COLUMN_NAME
                                  AND UPDATE_TYPE = 'WID_TABLE'),
        ODI_TRACE_FLG = '5' --DWScanner Update Sheet to track null
    WHERE EXISTS (SELECT 1 FROM X_DWS_TMP
                  WHERE TABLE_NAME = M.TABLE_NAME
                  AND COLUMN_NAME = M.COLUMN_NAME
                  AND UPDATE_TYPE = 'WID_TABLE');
    --Delete the Temp Data
    DELETE FROM X_DWS_TMP;
  END IF;
  UPDATE X_DWS_STATUS
  SET STATUS = 0,
      LOG_MSG = 'UPLOAD',
      MAIN_MSG = 'Completed Upload'
  WHERE STATUS = -1;
  COMMIT;
END;
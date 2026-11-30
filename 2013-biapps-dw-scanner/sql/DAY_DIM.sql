  /*=======================================================================
  RT_DIM_DAY
  This is day dimension which is materialized view for performance reasons
  Unique Columns
     * CAL_DATE
     * ROW_START_TIME, ROW_END_TIME  
  Usage
  Use DATE_JOIN >= ROW_START_TIME AND DATE_JOIN < ROW_END_TIME in RPD
  =======================================================================*/
DROP MATERIALIZED VIEW RT_DIM_DAY;
CREATE MATERIALIZED VIEW RT_DIM_DAY BUILD IMMEDIATE
                                                                      AS
  --Weeks start on Sunday: TRUNC(d+1,'IW')-1 is the Sunday on or before d.
  --'IW' (ISO Monday) does not depend on NLS_TERRITORY, unlike TRUNC(d,'Day').
  SELECT DIM_DATE                                                     AS CAL_DATE,
    LPAD(FLOOR((DIM_DATE - (TRUNC(TRUNC(DIM_DATE,'YY')+1,'IW')-1))/7)+1,2,'0') AS CAL_WEEK,
    TO_CHAR(DIM_DATE, 'MM')                                           AS CAL_MONTH,
    TO_NUMBER(TO_CHAR(DIM_DATE, 'Q'))                                 AS CAL_QTR,
    CEIL(TO_NUMBER(TO_CHAR(DIM_DATE, 'MM'))/6)                        AS CAL_HALF,
    TO_CHAR(DIM_DATE, 'YYYY')                                         AS CAL_YEAR,
    TO_CHAR(DIM_DATE, 'fmDay', 'NLS_DATE_LANGUAGE=ENGLISH')           AS DAY_NAME,
    1 + DIM_DATE - (TRUNC(DIM_DATE+1,'IW')-1)                         AS DAY_OF_WEEK,
    TO_CHAR(DIM_DATE, 'DD')                                           AS DAY_OF_MONTH,
    1 + DIM_DATE - TRUNC(DIM_DATE, 'YY')                              AS DAY_OF_YEAR,
    DIM_DATE                                                          AS ROW_START_TIME,
    DIM_DATE+1                                                        AS ROW_END_TIME
  FROM
    (SELECT DATE '1990-01-01' + ROWNUM - 1 AS DIM_DATE
    FROM DUAL
      CONNECT BY ROWNUM <= DATE '2050-12-31' - DATE '1990-01-01' + 1
    );
CREATE UNIQUE INDEX RT_DIM_DAY_U1 ON RT_DIM_DAY(CAL_DATE);
CREATE UNIQUE INDEX RT_DIM_DAY_U2 ON RT_DIM_DAY(ROW_START_TIME,ROW_END_TIME);
CREATE BITMAP INDEX RT_DIM_DAY_I1 ON RT_DIM_DAY(DAY_NAME);
CREATE BITMAP INDEX RT_DIM_DAY_I2 ON RT_DIM_DAY(CAL_WEEK);
CREATE BITMAP INDEX RT_DIM_DAY_I3 ON RT_DIM_DAY(CAL_MONTH);
CREATE BITMAP INDEX RT_DIM_DAY_I4 ON RT_DIM_DAY(CAL_QTR);
CREATE BITMAP INDEX RT_DIM_DAY_I5 ON RT_DIM_DAY(CAL_HALF);
CREATE BITMAP INDEX RT_DIM_DAY_I6 ON RT_DIM_DAY(CAL_YEAR);
CREATE BITMAP INDEX RT_DIM_DAY_I7 ON RT_DIM_DAY(DAY_OF_MONTH);
CREATE BITMAP INDEX RT_DIM_DAY_I8 ON RT_DIM_DAY(DAY_OF_YEAR);
  /*=======================================================================
  RT_DIM_WEEK
  This is week dimension derived from materialized view RT_DIM_DAY
  Unique Columns
  * CAL_YEAR, CAL_WEEK
  Usage
  Use DATE_JOIN >= ROW_START_TIME AND DATE_JOIN < ROW_END_TIME in RPD
  =======================================================================*/
CREATE OR REPLACE VIEW RT_DIM_WEEK
                  AS
  SELECT CAL_WEEK AS CAL_WEEK,
    CAL_YEAR      AS CAL_YEAR,
    CAL_DATE      AS CAL_WEEK_START_DT,
    CAL_DATE+6    AS CAL_WEEK_END_DT,
    CAL_DATE      AS ROW_START_TIME,
    CAL_DATE+7    AS ROW_END_TIME
  FROM RT_DIM_DAY
  WHERE DAY_NAME = 'Sunday';
  /*=======================================================================
  RT_DIM_MONTH
  This is month dimension derived from materialized view RT_DIM_DAY
  Unique Columns
  * CAL_YEAR, CAL_MONTH
  Usage
  Use DATE_JOIN >= ROW_START_TIME AND DATE_JOIN < ROW_END_TIME in RPD
  =======================================================================*/
CREATE OR REPLACE VIEW RT_DIM_MONTH
                                                 AS
  SELECT CAL_MONTH                               AS CAL_MONTH,
    CAL_QTR                                      AS CAL_QTR,
    CAL_HALF                                     AS CAL_HALF,
    CAL_YEAR                                     AS CAL_YEAR,
    CAL_DATE                                     AS CAL_MONTH_START_DT,
    LAST_DAY(CAL_DATE)                           AS CAL_MONTH_END_DT,
    TRUNC(CAL_DATE, 'Q')                         AS CAL_QTR_START_DT,
    LAST_DAY(ADD_MONTHS(TRUNC(CAL_DATE, 'Q'),2)) AS CAL_QTR_END_DT,
    CAL_DATE                                     AS ROW_START_TIME,
    LAST_DAY(CAL_DATE)+1                         AS ROW_END_TIME
  FROM RT_DIM_DAY
  WHERE DAY_OF_MONTH = '01';
  /*=======================================================================
  RT_DIM_QTR
  This is quarter dimension derived from materialized view RT_DIM_DAY
  Unique Columns
  * CAL_YEAR, CAL_QTR
  Usage
  Use DATE_JOIN >= ROW_START_TIME AND DATE_JOIN < ROW_END_TIME in RPD
  =======================================================================*/
CREATE OR REPLACE VIEW RT_DIM_QTR
                                                   AS
  SELECT CAL_QTR                                   AS CAL_QTR,
    CAL_HALF                                       AS CAL_HALF,
    CAL_YEAR                                       AS CAL_YEAR,
    TRUNC(CAL_DATE, 'Q')                           AS CAL_QTR_START_DT,
    LAST_DAY(ADD_MONTHS(TRUNC(CAL_DATE, 'Q'),2))   AS CAL_QTR_END_DT,
    TRUNC(CAL_DATE, 'Q')                           AS ROW_START_TIME,
    LAST_DAY(ADD_MONTHS(TRUNC(CAL_DATE, 'Q'),2))+1 AS ROW_END_TIME
  FROM RT_DIM_DAY
  WHERE MOD(CAL_MONTH,3) = 1
  AND DAY_OF_MONTH          ='01';
  /*=======================================================================
  RT_DIM_YEAR
  This is year dimension derived from materialized view RT_DIM_DAY
  Unique Columns
  * CAL_YEAR
  Usage
  Use DATE_JOIN >= ROW_START_TIME AND DATE_JOIN < ROW_END_TIME in RPD
  =======================================================================*/
CREATE OR REPLACE VIEW RT_DIM_YEAR
                                                    AS
  SELECT CAL_YEAR                                   AS CAL_YEAR,
    CAL_DATE                                        AS CAL_YEAR_START_DT,
    LAST_DAY(ADD_MONTHS(TRUNC(CAL_DATE, 'Q'),11))   AS CAL_YEAR_END_DT,
    CAL_DATE                                        AS ROW_START_TIME,
    LAST_DAY(ADD_MONTHS(TRUNC(CAL_DATE, 'Q'),11))+1 AS ROW_END_TIME
  FROM RT_DIM_DAY
  WHERE DAY_OF_MONTH = '01'
  AND CAL_MONTH      = '01';
  /*=======================================================================
  RT_DIM_GL_PERIOD
  This is GL Period dimension from EBS GL_PERIODS
  Unique Columns
  * PERIOD_SET_NAME
  * ADJUSTMENT_PERIOD_FLAG
  * PERIOD_TYPE
  * START_DATE
  Usage
  This is used to derive the GL Day Dimension
  =======================================================================*/
CREATE OR REPLACE VIEW RT_DIM_GL_PERIOD
                                                                                                                 AS
  SELECT GLP.PERIOD_SET_NAME                                                                                     AS PERIOD_SET_NAME ,
    GLP.ADJUSTMENT_PERIOD_FLAG                                                                                   AS ADJUSTMENT_PERIOD_FLAG ,
    GLP.PERIOD_TYPE                                                                                              AS PERIOD_TYPE ,
    GLP.PERIOD_NAME                                                                                              AS PERIOD_NAME ,
    GLP.PERIOD_NUM                                                                                               AS PERIOD_NUM ,
    GLP.QUARTER_NUM                                                                                              AS QUARTER_NUM ,
    GLP.PERIOD_YEAR                                                                                              AS PERIOD_YEAR ,
    GLP.START_DATE                                                                                               AS START_DATE ,
    GLP.END_DATE                                                                                                 AS END_DATE ,
    GLP.QUARTER_START_DATE                                                                                       AS QUARTER_START_DATE ,
    MAX(GLP.END_DATE) OVER(PARTITION BY GLP.PERIOD_SET_NAME , GLP.PERIOD_TYPE ,GLP.PERIOD_YEAR ,GLP.QUARTER_NUM) AS QUARTER_END_DATE,
    GLP.YEAR_START_DATE                                                                                          AS YEAR_START_DATE,
    MAX(GLP.END_DATE) OVER(PARTITION BY GLP.PERIOD_SET_NAME , GLP.PERIOD_TYPE ,GLP.PERIOD_YEAR)                  AS YEAR_END_DATE,
    --
    --LEAD(GLP.START_DATE) OVER(PARTITION BY  GLP.ADJUSTMENT_PERIOD_FLAG, GLP.PERIOD_SET_NAME, GLP.PERIOD_TYPE ORDER BY GLP.START_DATE, GLP.PERIOD_NAME) AS CHECK_START_DATE,
    --
    TRUNC(GLP.START_DATE) AS ROW_START_TIME ,
    TRUNC(GLP.END_DATE)+1 AS ROW_END_TIME
  FROM GL_PERIODS GLP;
  /*=======================================================================
  RT_DIM_GL_PERIOD_DAY
  This is time day dimension based on GL Period
  Unique Columns
  * PERIOD_SET_NAME
  * ADJUSTMENT_PERIOD_FLAG
  * PERIOD_TYPE
  ** DIM_DATE
  Usage
  Use DATE_JOIN >= ROW_START_TIME AND DATE_JOIN < ROW_END_TIME in RPD
  Also filter on correct PERIOD_SET, ADJUSTMENT_PERIOD_FLAG, PERIOD_TYPE
  =======================================================================*/
CREATE OR REPLACE VIEW RT_DIM_GL_PERIOD_DAY
                               AS
  SELECT DIM_DAY.CAL_DATE      AS CALENDAR_DATE,
    GLP.PERIOD_SET_NAME        AS PERIOD_SET_NAME ,
    GLP.ADJUSTMENT_PERIOD_FLAG AS ADJUSTMENT_PERIOD_FLAG ,
    GLP.PERIOD_TYPE            AS PERIOD_TYPE ,
    GLP.PERIOD_NAME            AS PERIOD_NAME ,
    GLP.PERIOD_NUM             AS PERIOD_NUM ,
    GLP.QUARTER_NUM            AS QUARTER_NUM ,
    GLP.PERIOD_YEAR            AS PERIOD_YEAR ,
    GLP.START_DATE             AS START_DATE ,
    GLP.END_DATE               AS END_DATE ,
    GLP.QUARTER_START_DATE     AS QUARTER_START_DATE ,
    GLP.QUARTER_END_DATE       AS QUARTER_END_DATE,
    GLP.YEAR_START_DATE        AS YEAR_START_DATE,
    GLP.YEAR_END_DATE          AS YEAR_END_DATE,
    --
    --LEAD(DIM_DAY.CAL_DATE) OVER(PARTITION BY GLP.ADJUSTMENT_PERIOD_FLAG, GLP.PERIOD_SET_NAME, GLP.PERIOD_TYPE ORDER BY DIM_DATE.DIM_DATE, GLP.PERIOD_NAME) AS  CHECK_CALENDAR_DATE
    --
    TRUNC(DIM_DAY.CAL_DATE)   AS ROW_START_TIME ,
    TRUNC(DIM_DAY.CAL_DATE)+1 AS ROW_END_TIME
  FROM RT_DIM_GL_PERIOD GLP ,
    RT_DIM_DAY DIM_DAY
  WHERE DIM_DAY.CAL_DATE BETWEEN GLP.START_DATE AND GLP.END_DATE;
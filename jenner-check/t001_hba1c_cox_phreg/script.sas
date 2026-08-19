/* Adapted from HbA1c.sas in this repository.
 *
 * The original script reads two restricted-access cohort datasets via
 * `libname mylib 'W:\MS_1490'` — MYLIB.MS1490 (participant survey/lab
 * data) and MYLIB.ONCOSOL_20240313 (cancer incidence follow-up). Those
 * datasets are never present in the repo (access-controlled study data),
 * so this bundle substitutes small, entirely synthetic DATALINES blocks
 * with the same column shapes the script reads, then runs the repo's own
 * categorization logic, merge, and survey-weighted Cox model unmodified.
 *
 * Categorization rule (DSHBA_CAT), the merge by ID, the PROC PHREG model
 * statement, weight/class/hazardratio, and the incidence-rate PROC SQL
 * summary below are copied verbatim from HbA1c.sas.
 */

/* Synthetic stand-in for mylib.MS1490 (participant-level survey data) */
data work.ms1490;
  input ID AGE DIABETES4 HBA1C_SI GENDERNUM BMI GPAQ_PAG2008
        ALCOHOL_USE CIGARETTE_USE US_BORN WEIGHT_FINAL_NORM_OVERALL;
  datalines;
1001 52 1 34 0 24.1 3 1 1 1 1.02
1002 61 2 41 1 29.8 2 2 3 0 0.94
1003 47 3 55 0 31.2 1 3 2 1 1.11
1004 58 1 31 1 22.7 4 1 1 1 0.88
1005 39 2 44 0 26.5 2 2 1 0 1.05
1006 66 3 52 1 33.9 1 1 3 1 0.97
1007 44 1 33 0 23.0 3 3 1 0 1.13
1008 55 3 61 1 28.4 2 2 2 1 0.91
1009 49 2 40 0 27.1 3 1 1 0 1.00
1010 62 3 58 1 30.6 1 2 3 1 0.85
1011 41 1 30 0 21.9 4 1 1 1 1.07
1012 57 2 43 1 25.3 2 3 2 0 0.96
1013 50 3 49 0 29.0 1 2 1 1 1.04
1014 45 1 35 1 24.8 3 1 1 0 0.92
1015 60 3 63 0 32.5 1 3 3 1 1.09
1016 38 2 42 1 26.0 2 1 1 0 0.99
1017 53 1 32 0 23.5 4 2 1 1 1.06
1018 64 3 57 1 31.8 1 1 2 1 0.90
1019 48 2 45 0 27.8 2 3 1 0 1.02
1020 42 1 29 1 22.0 3 1 1 0 1.11
;
run;

/* Synthetic stand-in for mylib.ONCOSOL_20240313 (cancer incidence follow-up) */
data work.oncosol_20240313;
  input ID ONCO_TIME ONCO_CANCERINC;
  datalines;
1001 8.2 0
1002 6.1 1
1003 4.4 1
1004 9.0 0
1005 7.5 0
1006 3.9 1
1007 8.8 0
1008 5.2 1
1009 7.9 0
1010 4.7 1
1011 9.3 0
1012 6.8 0
1013 5.9 1
1014 8.1 0
1015 4.0 1
1016 7.2 0
1017 8.6 0
1018 5.5 1
1019 6.9 0
1020 9.1 0
;
run;

/* --- from here down, unmodified from HbA1c.sas except mylib -> the two
       synthetic datasets above --- */

/* Step 1: Correct Categorization of HbA1c and Diabetes_SELF */
data work.categorized_hba1c;
    set work.ms1490;

    /* Categorization using both DIABETES4 and HBA1C_SI */
if DIABETES4 = 1 then DSHBA_CAT = 'Non-diabetic';
else if HBA1C_SI < 39 and (Diabetes4=1 or DIABETES4 = 2 or DIABETES4 = 3) then DSHBA_CAT = '<5.9';
    else if HBA1C_SI >= 39 and HBA1C_SI < 48 and (Diabetes4=1 or DIABETES4 = 2 or DIABETES4 = 3) then DSHBA_CAT = '5.9-6.8';
    else if HBA1C_SI >= 48 and (Diabetes4=1 or DIABETES4 = 2 or DIABETES4 = 3) then DSHBA_CAT = '>6.9';


    /* Keep relevant variables */
    keep ID DIABETES4 DSHBA_CAT WEIGHT_FINAL_NORM_OVERALL AGE GENDERNUM BMI GPAQ_PAG2008 ALCOHOL_USE CIGARETTE_USE US_BORN;
run;
proc freq data=work.categorized_hba1c;
    tables DSHBA_CAT;
    title 'Frequency Distribution of Diabetes Duration Categories';
run;

/* Step 2: Merge the datasets */
data work.merged_data;
    merge work.oncosol_20240313 (in=a) work.categorized_hba1c (in=b);
    by ID;
    if a and b;
run;
proc phreg data=work.merged_data;
    class DSHBA_CAT(ref='Non-diabetic') ALCOHOL_USE CIGARETTE_USE US_BORN GPAQ_PAG2008 GENDERNUM / param=ref;
    model ONCO_TIME*ONCO_CANCERINC(0) = DSHBA_CAT ALCOHOL_USE CIGARETTE_USE AGE US_BORN BMI GPAQ_PAG2008 GENDERNUM / ties=EFRON;
    hazardratio DSHBA_CAT / diff=ref;
	 weight WEIGHT_FINAL_NORM_OVERALL;
    output out=work.cox_output;
run;
proc sql noprint;
    select sum(ONCO_CANCERINC) into :total_cancer_events
    from work.merged_data
    where ONCO_CANCERINC = 1;
quit;
proc sql;
    create table work.final_summary as
    select DSHBA_CAT,
           sum(ONCO_TIME) as Person_Years,
           sum(ONCO_CANCERINC) as Cancer_Events, /* Summing cancer incidence */
           (sum(ONCO_CANCERINC) / sum(ONCO_TIME) * 1000) as IR_per_1000_PY,
           (calculated Cancer_Events / sum(ONCO_CANCERINC) * 100) as Cancer_Event_Percent
    from work.merged_data
    group by DSHBA_CAT;
quit;
proc print data=work.final_summary label;
    var DSHBA_CAT Person_Years Cancer_Events Cancer_Event_Percent IR_per_1000_PY;
    title 'Summary of Cancer Events by Diabetes Category';
run;

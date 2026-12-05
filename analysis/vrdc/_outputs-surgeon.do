set logtype text
capture log close
local logdate = string( d(`c(current_date)'), "%dCYND" )

******************************************************************
**	Title:		Analysis, surgeon as the unit of choice: outputs from the
**			estimates of both models and the supplemental checks
**	Author:		Ian McCarthy
**	Date Updated:	12/4/2026
**	Notes:		Runs after _main-surgeon.do and analysis/vrdc/A7_fwd-estimation.R,
**			which writes the forward-looking estimates under the
**			StructureForward prefix. O = output from the estimates,
**			S = supplemental checks and descriptives.
**			_outputs-practice.do is the same with _unit-practice.do and
**			the practice folders, and runs only the scripts defined
**			for a practice.
******************************************************************

set more off
global ROOT_PATH "/home/imc969/files/dua_027710/"
global DATA_SAS "/sas/vrdc/data/dua/dua_027710/files/Users/imc969/libs/"
global DATA_UPLOAD "${ROOT_PATH}data-external/"
global PROJ_PATH "${ROOT_PATH}pcp-referrals/"
global CODE_FILES "${PROJ_PATH}analysis/"
adopath + "${ROOT_PATH}stata-ado"
do "${PROJ_PATH}data-code/stata/_programs.do"
do "${PROJ_PATH}data-code/stata/_unit-surgeon.do"
do "${CODE_FILES}_programs.do"

global DATA_FINAL "${PROJ_PATH}data/surgeon/"
global RESULTS_FINAL "${PROJ_PATH}results/surgeon/"
global RESULTS_BASE "${RESULTS_FINAL}"
global LOG_PATH "${PROJ_PATH}logs/surgeon/"
cd "${PROJ_PATH}temp/surgeon/"

global SPEC_MIN=20	/* minimum yearly operations to enter a choice set */
global OUTSIDE_OPTION=0

** the forward-looking estimates must exist; their market sizes are merged in as A6 does for the myopic ones
capture confirm file "${RESULTS_FINAL}StructureForwardHRR_CoefFull_rhobar.dta"
if _rc!=0 {
	display as error "StructureForwardHRR_CoefFull_rhobar.dta not found: run analysis/vrdc/A7_fwd-estimation.R first"
	exit 601
}
import delimited using "${RESULTS_FINAL}Convergence_FWD.csv", clear
capture drop patients pcp_total spec_total mean_choice_size spec_hhi
merge m:1 hrr using hrr_size, keep(master match) nogenerate keepusing(patients pcp_total spec_total mean_choice_size spec_hhi)
export delimited using "${RESULTS_FINAL}Convergence_FWD.csv", replace

** O: output, by model
foreach model in Myopic FWD {
	global MODEL_TYPE "`model'"
	do "${CODE_FILES}O1_coef-tables.do"
	do "${CODE_FILES}O2_baseline.do"
	do "${CODE_FILES}O3_model-diagnostics.do"
	foreach cf in current full fullfam fullnofe {
		global CF_NAME "`cf'"
		do "${CODE_FILES}O4_counterfactuals.do"
	}
	do "${CODE_FILES}O5_counterfactuals-qualmax.do"
	do "${CODE_FILES}O6_figures.do"
}
do "${CODE_FILES}O7_paper-numbers.do"

** S: supplemental
do "${CODE_FILES}S1_diagnostics.do"
do "${CODE_FILES}S2_pcp-assignment.do"
do "${CODE_FILES}S3_first-stage.do"
do "${CODE_FILES}S4_uniqueness.do"
do "${CODE_FILES}S5_risk-adjustment.do"
do "${CODE_FILES}S6_sample-descriptives.do"
do "${CODE_FILES}S7_congestion-yearly.do"

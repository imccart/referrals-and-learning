set logtype text
capture log close
local logdate = string( d(`c(current_date)'), "%dCYND" )

******************************************************************
**	Title:		Analysis, surgeon as the unit of choice: data preparation,
**			reduced form, and the myopic estimation
**	Author:		Ian McCarthy
**	Date Updated:	12/4/2026
**	Notes:		A = analysis (data preparation, reduced form, estimation).
**			The forward-looking model is then estimated in R
**			(analysis/vrdc/A7_fwd-estimation.R, run in RStudio from the
**			project root), and _outputs-surgeon.do runs the O (output)
**			and S (supplemental) scripts for both models.
**			_main-practice.do is the same with _unit-practice.do and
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

** A: analysis
do "${CODE_FILES}A1_intermediate-data.do"
do "${CODE_FILES}A2_descriptives.do"
do "${CODE_FILES}A3_rereferral.do"
do "${CODE_FILES}A4_mnl-sensitivities.do"
do "${CODE_FILES}A5_congestion-instrument.do"
do "${CODE_FILES}A6_structural-estimation.do"

display as text "Next: analysis/vrdc/A7_fwd-estimation.R in RStudio (UNIT surgeon), then _outputs-surgeon.do"

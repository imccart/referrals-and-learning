******************************************************************
**	Title:		Practice definition check
**	Author:		Ian McCarthy
**	Date Created:	12/8/2026
**	Notes:		Reads the surgeon-level referrals and the surgeon run's
**			yearly operation counts, so _build-surgeon.do and A1 of
**			_main-surgeon.do must have run. Established PCPs, surgeons
**			with at least SPEC_MIN operations in the year, 2013-2018.
**			For the practice as the surgeon's billing TIN and as TIN by
**			the surgeon's main office zip: surgeons per practice, and
**			how often two of a PCP's referrals to a practice go to the
**			same surgeon, against the rate if the practice routed each
**			patient across its surgeons in proportion to their shares of
**			its referrals. Writes PracticeCheck.csv.
******************************************************************

use Practice_ID Specialist_ID spec_phy_tin1 spec_phy_zip_perf1 EstPCPMatch Year ///
	using "${PROJ_PATH}data/surgeon/EstReferrals.dta", clear
keep if EstPCPMatch==3 & Year>=2013
merge m:1 Specialist_ID Year using "${PROJ_PATH}temp/surgeon/temp_spec_yearly.dta", ///
	keep(master match) nogenerate keepusing(yearly_ops)
keep if yearly_ops>=${SPEC_MIN} & yearly_ops!=.
local n_all=_N
drop if spec_phy_tin1==.
gen double prac_tin=spec_phy_tin1
egen double prac_tinzip=group(spec_phy_tin1 spec_phy_zip_perf1), missing

tempfile check
tempname post
postfile `post' str6 practice str60 statistic double value using "`check'", replace
post `post' ("all") ("share of referrals with a surgeon TIN") (_N/`n_all')

foreach p in tin tinzip {
	preserve

	** surgeons per practice over 2013-2018
	bys prac_`p' Specialist_ID: gen first_spec=(_n==1)
	bys prac_`p': egen surgeons=total(first_spec)
	bys prac_`p': gen first_prac=(_n==1)
	qui count if first_prac
	post `post' ("`p'") ("practices") (r(N))
	qui sum surgeons if first_prac, detail
	post `post' ("`p'") ("surgeons per practice, mean") (r(mean))
	post `post' ("`p'") ("surgeons per practice, p50") (r(p50))
	post `post' ("`p'") ("surgeons per practice, p90") (r(p90))
	post `post' ("`p'") ("surgeons per practice, p99") (r(p99))
	qui sum surgeons, detail
	post `post' ("`p'") ("surgeons in referral's practice, mean") (r(mean))
	post `post' ("`p'") ("surgeons in referral's practice, p50") (r(p50))
	gen solo=(surgeons==1)
	qui sum solo
	post `post' ("`p'") ("share of referrals to one-surgeon practices") (r(mean))

	** under routing, two referrals to the practice go to the same surgeon with
	** probability equal to the sum of the surgeons' squared shares
	bys prac_`p' Specialist_ID: gen n_spec=_N
	bys prac_`p': gen n_prac=_N
	gen double sq_share=first_spec*(n_spec/n_prac)^2
	bys prac_`p': egen double same_routing=total(sq_share)

	** each PCP's referrals to the practice: pairs of referrals, and pairs to the same surgeon
	bys Practice_ID prac_`p' Specialist_ID: gen n_pcp_spec=_N
	bys Practice_ID prac_`p' Specialist_ID: gen first_pcp_spec=(_n==1)
	bys Practice_ID prac_`p': gen n_pcp=_N
	gen double same_pairs_spec=first_pcp_spec*n_pcp_spec*(n_pcp_spec-1)/2
	bys Practice_ID prac_`p': egen double same_pairs=total(same_pairs_spec)
	gen eligible=(n_pcp>=2 & surgeons>=2)
	qui sum eligible
	post `post' ("`p'") ("share of referrals in PCP-practice pairs with 2+ referrals") (r(mean))

	bys Practice_ID prac_`p': keep if _n==1 & eligible
	qui count
	post `post' ("`p'") ("PCP-practice pairs") (r(N))
	gen double all_pairs=n_pcp*(n_pcp-1)/2
	gen double routing_pairs=all_pairs*same_routing
	collapse (sum) same_pairs all_pairs routing_pairs
	post `post' ("`p'") ("referral pairs to the same surgeon, observed") (same_pairs[1]/all_pairs[1])
	post `post' ("`p'") ("referral pairs to the same surgeon, under routing") (routing_pairs[1]/all_pairs[1])

	restore
}
postclose `post'

use "`check'", clear
export delimited using "${RESULTS_FINAL}PracticeCheck.csv", replace

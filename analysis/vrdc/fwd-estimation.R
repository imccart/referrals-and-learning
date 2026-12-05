## Forward-looking estimation on the seat: the quality-learning model with the
## fitted-DP continuation of analysis/simulation/forward-looking/fitted.R in
## place of the Brezzi-Lai index, one market at a time from the EstData_HRR
## files A1 writes. Runs standalone in RStudio from the project root after
## _main-<unit>.do and before _outputs-<unit>.do. For each market and eta it
## writes what A6 writes for the myopic model, under the StructureForward
## prefix: the coefficient block (StructureForwardHRR_CoefFull_rhobar.dta, the
## layout O1 reads), Convergence_FWD.csv, the chosen alternative's
## log-likelihood per referral (temp/<unit>/temp_ll_FWD_<hrr>_<eta>.dta, for
## O7's Vuong test), and the continuation value of every alternative at the
## estimates (EV_FWD.dta, for O2). The problem is stationary with beta = 0.95.
## alpha is profiled over a grid around the myopic estimate; its standard
## error comes from the profile's curvature and is stored relative to the
## estimate, as O1 expects; the other standard errors come from the outer
## product of the referral-level scores. Results are written after every
## market, and a market and eta already in Convergence_FWD.csv is skipped, so
## an interrupted run resumes. UNIT and root can be set before sourcing (the
## test harness does); otherwise the surgeon unit in the working directory.

if (!exists("UNIT")) UNIT <- "surgeon"
if (!exists("root")) root <- "."

pacman::p_load(haven, matrixStats, nnet, tidyverse)
source("analysis/simulation/forward-looking/dp.R")
source("analysis/simulation/forward-looking/estimators.R")
source("analysis/simulation/forward-looking/fitted.R")

data_path <- file.path(root, "data", UNIT)
results_path <- file.path(root, "results", UNIT)
temp_path <- file.path(root, "temp", UNIT)
beta <- 0.95
fmly_levels <- c(1, 2, 3, 4, 5, 7, 10, 15, 20)

## one market's estimation data as the matrices the estimators take: rows are
## referrals, columns the period-specific alternatives of A6 (NPI-a before
## 2016, NPI-b from 2016; the most frequent surgeon is the base, one column
## for both periods, first). Alternatives never chosen in their period are
## dropped, as in A6. An alternative outside a referral's choice set has zero
## counts and FALSE in avail
market_data <- function(d, eta) {
  d <- d %>%
    mutate(time_period = as.integer(Year > 2015), npi = sprintf("%.0f", Specialist_ID)) %>%
    group_by(npi, time_period) %>%
    filter(any(choice == 1)) %>%
    ungroup()
  base <- d %>% count(npi) %>% arrange(desc(n), npi) %>% slice(1) %>% pull(npi)
  d <- d %>% mutate(alt = if_else(npi == base, npi, paste0(npi, if_else(time_period == 0, "-a", "-b"))))
  alts <- c(base, sort(setdiff(unique(d$alt), base)))
  cases <- sort(unique(d$casevar))
  r <- match(d$casevar, cases)
  c <- match(d$alt, alts)
  N <- length(cases)
  J <- length(alts)
  fill <- function(x, empty) {
    M <- matrix(empty, N, J)
    M[cbind(r, c)] <- x
    M
  }
  list(n = fill(d$pair_patients_run, 0), k = fill(d$pair_success_run, 0), dist = fill(d$diff_dist, 0),
       avail = fill(TRUE, FALSE), choice = max.col(fill(d$choice, 0), ties.method = "first"),
       J = J, kappa = rep(0, length(fmly_levels)), fam_form = "bins", rho = d$rho[1], eta = eta, beta = beta,
       n_solve = Inf, t_made = rep(0, N),
       cases = cases, alts = alts, referral = d$referral[match(cases, d$casevar)],
       pcps = n_distinct(d$Practice_ID), surgeons = n_distinct(d$npi), hrr = d$hrr[1])
}

## the myopic logit for the bracket, the fitted solve and profile, the
## standard errors, and the per-referral log-likelihood and the continuation
## at the estimates
estimate_market <- function(sim) {
  myopic <- fit_clogit(belief_mean(sim), sim)
  alpha_grid <- max(myopic$alpha, 0.05) * seq(0.5, 2, length.out = 7)
  fit <- fit_fitted(sim, alpha_grid, myopic, n_train = 4000)
  m <- belief_mean(sim)
  ev_at <- function(a) fitted_ev(fit$sol, sim$n, sim$k, sim$t_made, a, sim$avail)
  ev <- ev_at(fit$alpha)
  h <- 0.05 * fit$alpha
  ll_at <- function(a) fit_clogit(NULL, sim, offset = a * m + beta * ev_at(a), fit_alpha = FALSE, start = c(fit$kappa, fit$pi, fit$xi))$ll
  curvature <- (ll_at(fit$alpha + h) - 2 * fit$ll + ll_at(fit$alpha - h)) / h^2
  U <- fit$alpha * m + static_utility(sim, fit$kappa, fit$pi, fit$xi) + beta * ev
  U[!sim$avail] <- -Inf
  P <- row_softmax(U)
  Y <- matrix(0, nrow(U), sim$J)
  Y[cbind(seq_len(nrow(U)), sim$choice)] <- 1
  R <- Y - P
  ## scores by referral: familiarity bins, distance, then each surgeon effect
  S <- cbind(sapply(fam_design(sim$n, sim$fam_form), function(Xb) rowSums(R * Xb)), rowSums(R * sim$dist), R[, -1, drop = FALSE])
  identified <- colSums(abs(S)) > 0
  se <- rep(NA_real_, ncol(S))
  se[identified] <- tryCatch(sqrt(pmax(diag(solve(crossprod(S[, identified, drop = FALSE]))), 0)), error = function(e) NA_real_)
  nb <- length(fmly_levels)
  list(alpha = fit$alpha, se_alpha = 1 / sqrt(max(-curvature, 1e-12)), kappa = fit$kappa, se_kappa = se[seq_len(nb)],
       pi = fit$pi, se_pi = se[nb + 1], xi = fit$xi, se_xi = se[-seq_len(nb + 1)], ll = fit$ll, edge = fit$edge,
       myopic_alpha = myopic$alpha, ll_case = log(P[cbind(seq_len(nrow(P)), sim$choice)]), ev = ev,
       passes = fit$sol$iterations, solve_converged = fit$sol$converged)
}

## the coefficient block in the layout A6 writes and O1 reads: four header
## rows, alpha as belief_s with its standard error relative to the estimate,
## distance, the familiarity bins that occur in the market, the base surgeon
## at zero, then the period-specific surgeon effects
coef_block <- function(est, sim) {
  present <- seq_along(fmly_levels) %in% fam_bin(sim$n[sim$avail])
  header <- function(name, value) tibble(coef_name = name, coef_val = value, coef_se = sqrt(abs(value)))
  bind_rows(header("hrr", sim$hrr), header("eta", sim$eta), header("converged", as.numeric(est$edge == 0)), header("log_like", est$ll),
            tibble(coef_name = "belief_s", coef_val = est$alpha, coef_se = est$se_alpha / est$alpha),
            tibble(coef_name = "diff_dist", coef_val = est$pi, coef_se = est$se_pi),
            tibble(coef_name = paste0("fmly_np_", fmly_levels), coef_val = est$kappa, coef_se = est$se_kappa)[present, ],
            tibble(coef_name = sim$alts[1], coef_val = 0, coef_se = 0),
            tibble(coef_name = sim$alts[-1], coef_val = est$xi, coef_se = est$se_xi))
}

## Markets --------------------------------------------------------------------

coef_file <- file.path(results_path, "StructureForwardHRR_CoefFull_rhobar.dta")
convergence_file <- file.path(results_path, "Convergence_FWD.csv")
ev_file <- file.path(results_path, "EV_FWD.dta")
blocks <- if (file.exists(coef_file)) list(read_dta(coef_file)) else list()
convergence <- if (file.exists(convergence_file)) list(read_csv(convergence_file, show_col_types = FALSE)) else list()
ev_rows <- if (file.exists(ev_file)) list(read_dta(ev_file)) else list()
done <- bind_rows(convergence)

for (i in 1:457) {
  market_file <- file.path(data_path, sprintf("EstData_HRR%d.dta", i))
  if (!file.exists(market_file)) next
  d <- read_dta(market_file) %>%
    select(Practice_ID, Specialist_ID, choice, referral, casevar, pair_patients_run, pair_success_run, diff_dist, Year, rho, hrr)
  for (eta in c(1, 5)) {
    if (nrow(done) && any(done$hrr == i & done$eta == eta)) next
    t0 <- Sys.time()
    set.seed(1000 * i + eta)
    sim <- market_data(d, eta)
    est <- tryCatch(estimate_market(sim), error = function(e) e)
    if (inherits(est, "error")) {
      convergence[[length(convergence) + 1]] <- tibble(hrr = i, eta = eta, cases = length(sim$cases), surgeons = sim$surgeons, pcps = sim$pcps,
                                                      rc = 1, converged = 0, scale_iter = NA_real_, scale_converged = NA_real_, attempt = 1)
      cat(sprintf("HRR %d eta %d: failed (%s)\n", i, eta, conditionMessage(est)))
      next
    }
    blocks[[length(blocks) + 1]] <- coef_block(est, sim)
    convergence[[length(convergence) + 1]] <- tibble(hrr = i, eta = eta, cases = length(sim$cases), surgeons = sim$surgeons, pcps = sim$pcps,
                                                    rc = 0, converged = as.numeric(est$edge == 0), scale_iter = est$passes,
                                                    scale_converged = as.numeric(est$solve_converged), attempt = 1)
    write_dta(tibble(referral = sim$referral, ll_case = est$ll_case), file.path(temp_path, sprintf("temp_ll_FWD_%d_%d.dta", i, eta)))
    at <- which(sim$avail, arr.ind = TRUE)
    ev_rows[[length(ev_rows) + 1]] <- tibble(hrr = i, eta = eta, casevar = sim$cases[at[, 1]],
                                             Specialist_ID = as.numeric(sub("-[ab]$", "", sim$alts[at[, 2]])), ev = est$ev[at])
    cat(sprintf("HRR %d eta %d: alpha %.3f (myopic %.3f), %d solve passes, %.1f min\n",
                i, eta, est$alpha, est$myopic_alpha, est$passes, as.numeric(Sys.time() - t0, units = "mins")))
  }
  write_dta(bind_rows(blocks), coef_file)
  write_csv(bind_rows(convergence), convergence_file, na = "")
  write_dta(bind_rows(ev_rows), ev_file)
}

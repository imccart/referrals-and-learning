## Estimators on a simulated dataset. Utility in the data-generating process
## is alpha*m + f(e) + pi*d + xi_j + beta*EV + a logit shock, with m the
## belief mean, f(e) familiarity in the referral count, d distance, xi_j the
## surgeon effect, and EV the continuation value of the quality-learning
## problem. Every estimator is a conditional logit on the static terms and a
## belief term:
##   myopic    alpha*m, so no continuation
##   dp_exact  alpha*m + beta*EV with EV from the exact solve (dp.R), the
##             benchmark where the state space allows it
##   fitted    alpha*m + beta*EV with EV from the fitted value function, the
##             estimator for the data
## The logit, the profile over alpha, and the fitted estimator are the data's
## own code, analysis/vrdc/fwd-solver.R; this file adds the exact benchmark
## and the comparison.

## the exact solve handles a vector of alphas in one pass, one column each
fit_dp <- function(sim, alpha_grid, start) {
  profile_alpha(sim, alpha_grid, start, function(alpha) {
    ev <- dp_ev(solve_dp(sim$enum, alpha, sim$rho, sim$eta, sim$beta), sim$n, sim$k)
    lapply(seq_along(alpha), function(a) ev[, , a])
  })
}

## one row per estimator with its elapsed seconds; kappa_dev (signed) and
## kappa_abs are over the familiarity bins that occur in the data, xi_dev is
## the mean absolute error of the surgeon effects. The exact DP runs only
## where the dataset was generated from it. The profile's alpha grid brackets
## the myopic estimate, half to twice it, with a floor for an estimate near
## zero; dp_edge flags a profile whose best grid point is an end
estimate_all <- function(sim, estimators = c("myopic", "dp_exact", "fitted")) {
  present <- if (sim$fam_form == "bins") seq_along(sim$kappa) %in% fam_bin(sim$n) else rep(TRUE, length(sim$kappa))
  timed <- function(expr) {
    t0 <- Sys.time()
    fit <- expr
    fit$seconds <- as.numeric(Sys.time() - t0, units = "secs")
    fit
  }
  myopic <- timed(fit_myopic(sim))
  alpha_grid <- max(myopic$alpha, 0.1) * seq(0.5, 2, length.out = 7)
  fits <- list(myopic = myopic)
  if ("dp_exact" %in% estimators && !is.null(sim$enum)) fits$dp_exact <- timed(fit_dp(sim, alpha_grid, myopic))
  if ("fitted" %in% estimators) fits$fitted <- timed(fit_fitted(sim, alpha_grid, myopic))
  bind_rows(lapply(names(fits), function(e) {
    tibble(estimator = e, alpha_hat = fits[[e]]$alpha,
           kappa_dev = mean((fits[[e]]$kappa - sim$kappa)[present]),
           kappa_abs = mean(abs(fits[[e]]$kappa - sim$kappa)[present]),
           pi_hat = fits[[e]]$pi, xi_dev = mean(abs(fits[[e]]$xi - sim$xi[-1])),
           ll = fits[[e]]$ll, dp_edge = if (!is.null(fits[[e]]$edge)) fits[[e]]$edge else NA_real_,
           seconds = fits[[e]]$seconds)
  }))
}

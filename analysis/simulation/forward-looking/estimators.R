## Estimators on a simulated dataset. Utility in the data-generating process
## is alpha*m + f(e) + pi*d + xi_j + beta*EV + a logit shock, with m the
## belief mean, f(e) familiarity in the referral count, d distance, xi_j the
## surgeon effect, and EV the continuation value of the quality-learning
## problem. Every estimator is a conditional logit on the static terms and a
## belief term:
##   myopic    alpha*m, so no continuation
##   dp_exact  alpha*m + beta*EV with EV from the exact solve (dp.R), the
##             benchmark where the state space allows it
##   fitted    alpha*m + beta*EV with EV from the fitted value function
##             (fitted.R), the estimator for the data
## The continuation depends on alpha, so dp_exact and fitted are estimated by
## profile likelihood over alpha.

## Conditional logit ----------------------------------------------------------

row_softmax <- function(V) {
  E <- exp(V - do.call(pmax, as.data.frame(V)))
  E / rowSums(E)
}

clogit_ll <- function(V, choice) {
  vmax <- do.call(pmax, as.data.frame(V))
  sum(V[cbind(seq_along(choice), choice)] - vmax - log(rowSums(exp(V - vmax))))
}

belief_mean <- function(sim) (sim$rho * sim$eta + sim$k) / (sim$eta + sim$n)

## familiarity, distance, and the surgeon effects; xi has J - 1 entries, the
## first surgeon being the reference
static_utility <- function(sim, kappa, pi, xi) {
  fam_term(sim$n, kappa, sim$fam_form) + pi * sim$dist + matrix(c(0, xi), nrow(sim$n), sim$J, byrow = TRUE)
}

## conditional logit of the choice on a belief term X (coefficient alpha,
## when fit_alpha) and the static terms, with an optional offset. The
## gradient is analytic: each parameter's score is the sum over rows and
## surgeons of (chosen - probability) times that parameter's regressor. An
## alternative not in the row's choice set (sim$avail FALSE) gets utility
## -Inf, so it has zero probability and no score
fit_clogit <- function(X, sim, offset = 0, fit_alpha = TRUE, start = NULL) {
  nb <- length(sim$kappa)
  J <- sim$J
  if (!fit_alpha) X <- 0
  X_fam <- fam_design(sim$n, sim$fam_form)
  Y <- matrix(0, nrow(sim$n), J)
  Y[cbind(seq_along(sim$choice), sim$choice)] <- 1
  unpack <- function(p) {
    a <- if (fit_alpha) p[1] else 0
    s <- if (fit_alpha) p[-1] else p
    list(alpha = a, kappa = s[seq_len(nb)], pi = s[nb + 1], xi = s[(nb + 2):(nb + J)])
  }
  utility <- function(q) {
    U <- q$alpha * X + static_utility(sim, q$kappa, q$pi, q$xi) + offset
    if (!is.null(sim$avail)) U[!sim$avail] <- -Inf
    U
  }
  f <- function(p) -clogit_ll(utility(unpack(p)), sim$choice)
  g <- function(p) {
    R <- Y - row_softmax(utility(unpack(p)))
    -c(if (fit_alpha) sum(R * X), sapply(X_fam, function(Xb) sum(R * Xb))[seq_len(nb)], sum(R * sim$dist), colSums(R)[-1])
  }
  if (is.null(start)) start <- rep(0, nb + J)
  opt <- optim(c(if (fit_alpha) 0, start), f, g, method = "BFGS", control = list(maxit = 500))
  c(unpack(opt$par), ll = -opt$value)
}

fit_myopic <- function(sim) fit_clogit(belief_mean(sim), sim)

## Profile likelihood over alpha ----------------------------------------------

## ev_at(alpha) returns one continuation matrix per alpha in the vector. A
## grid brackets the maximum and optimize() refines it between the neighbors
## of the best grid point, to a hundredth of the grid spacing. edge is 1 when
## the best grid point is the first or last
profile_alpha <- function(sim, alpha_grid, start, ev_at) {
  m <- belief_mean(sim)
  profile <- function(alpha) {
    ev <- ev_at(alpha)
    lapply(seq_along(alpha), function(a) {
      fit_clogit(NULL, sim, offset = alpha[a] * m + sim$beta * ev[[a]], fit_alpha = FALSE,
                 start = c(start$kappa, start$pi, start$xi))
    })
  }
  ll <- sapply(profile(alpha_grid), `[[`, "ll")
  best <- which.max(ll)
  lo <- alpha_grid[max(best - 1, 1)]
  hi <- alpha_grid[min(best + 1, length(alpha_grid))]
  opt <- optimize(function(a) profile(a)[[1]]$ll, c(lo, hi), maximum = TRUE, tol = (hi - lo) / 100)
  fit <- profile(opt$maximum)[[1]]
  list(alpha = opt$maximum, kappa = fit$kappa, pi = fit$pi, xi = fit$xi, ll = fit$ll,
       edge = as.numeric(best %in% c(1, length(alpha_grid))))
}

## the exact solve handles a vector of alphas in one pass, one column each
fit_dp <- function(sim, alpha_grid, start) {
  profile_alpha(sim, alpha_grid, start, function(alpha) {
    ev <- dp_ev(solve_dp(sim$enum, alpha, sim$rho, sim$eta, sim$beta), sim$n, sim$k)
    lapply(seq_along(alpha), function(a) ev[, , a])
  })
}

## All estimators on one dataset ---------------------------------------------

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

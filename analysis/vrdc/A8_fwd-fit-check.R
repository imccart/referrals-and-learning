## Fit checks for the fitted-DP forward-looking estimator, run on the seat after
## A7_fwd-estimation.R and standalone from it (it uses _programs.R unchanged).
## On two small, two median, and two large markets (eta = 1) it re-solves and
## re-estimates with networks of 8, 16, and 32 units at three weight decays, a
## second-order polynomial sieve, and a linear regression, and records the
## estimates, the in-sample and held-out Bellman error, and the share of network
## fits that stopped at the iteration cap. The 16-unit network at decay 0.001
## repeats A7 with A7's seed, so its alpha should equal A7's. That fit also
## gives PCP-clustered standard errors, and two markets get a PCP bootstrap.

UNIT <- "surgeon"

library(haven)
library(matrixStats)
library(nnet)
library(tidyverse)
source("analysis/_programs.R")

data_path <- file.path("data", UNIT)
results_path <- file.path("results", UNIT)
beta <- 0.95
fmly_levels <- c(1, 2, 3, 4, 5, 7, 10, 15, 20)

## one market as A7 builds it, plus each referral's PCP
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
       n_solve = Inf, t_made = rep(0, N), alts = alts, pcp = d$Practice_ID[match(cases, d$casevar)],
       surgeons = n_distinct(d$npi))
}

## Approximators --------------------------------------------------------------
## each takes the state statistics, the target, and the previous fit, and
## returns what predict_net() reads; capped is 1 when nnet stopped at maxit

net_fitter <- function(units, decay) {
  function(X, y, prev) {
    fit <- fit_net(X, y, size = units, decay = decay, Wts = if (is.null(prev)) NULL else prev$net$wts)
    fit$capped <- fit$net$convergence
    fit
  }
}

## least squares on a basis of the standardized statistics
predict.basisfit <- function(object, newdata, ...) as.vector(object$basis(newdata) %*% object$coef)
basis_fitter <- function(basis) {
  function(X, y, prev) {
    keep <- colSds(X) > 0
    X <- X[, keep, drop = FALSE]
    mu <- colMeans(X)
    s <- colSds(X)
    y_mu <- mean(y)
    y_s <- max(sd(y), 1e-8)
    Z <- basis(scale(X, mu, s))
    coef <- qr.coef(qr(Z), (y - y_mu) / y_s)
    coef[is.na(coef)] <- 0
    list(net = structure(list(basis = basis, coef = coef), class = "basisfit"), keep = keep, mu = mu, s = s,
         y_mu = y_mu, y_s = y_s, rmse = sqrt(mean((as.vector(Z %*% coef) * y_s + y_mu - y)^2)), sd_y = sd(y), capped = 0)
  }
}
linear_basis <- function(Z) cbind(1, Z)
quadratic_basis <- function(Z) {
  pairs <- combn(ncol(Z), 2)
  cbind(1, Z, Z^2, Z[, pairs[1, ]] * Z[, pairs[2, ]])
}

approximators <- bind_rows(expand_grid(method = "net", units = c(8, 16, 32), decay = c(1e-4, 1e-3, 1e-2)),
                           tibble(method = c("sieve", "linear"), units = NA_real_, decay = NA_real_))
fitter_for <- function(method, units, decay) {
  switch(method, net = net_fitter(units, decay), sieve = basis_fitter(quadratic_basis), linear = basis_fitter(linear_basis))
}

## Solve and estimate ---------------------------------------------------------

## successor values with a row-specific alpha, in batches
batched_ev <- function(n, k, alpha, rho, eta, avail, fit, cells = 2e7) {
  ev <- matrix(NA_real_, nrow(n), ncol(n))
  for (chunk in split(seq_len(nrow(n)), ceiling(seq_len(nrow(n)) / max(1, floor(cells / ncol(n)^2))))) {
    ev[chunk, ] <- successor_ev(n[chunk, , drop = FALSE], k[chunk, , drop = FALSE], alpha[chunk], rho, eta, beta, Inf, fit,
                                avail[chunk, , drop = FALSE])
  }
  ev
}

## the stationary solve of solve_fitted() with any approximator; also returns
## the training alphas and the surgeon behind each training successor
solve_check <- function(n, k, alpha_range, rho, eta, avail, fitter, tol = 0.02, max_iter = 150) {
  N <- nrow(n)
  alpha <- alpha_range[1] + diff(alpha_range) * ((seq_len(N) * (sqrt(5) - 1) / 2) %% 1)
  at <- cbind(seq_len(N), max.col(matrix(runif(N * ncol(n)), N) * avail, ties.method = "first"))
  n1 <- n
  n1[at] <- n1[at] + 1
  k1 <- k
  k1[at] <- k1[at] + rbinom(N, 1, beliefs(n, k, rho, eta)$m[at])
  nn <- rbind(n, n1)
  kk <- rbind(k, k1)
  aa <- c(alpha, alpha)
  av <- rbind(avail, avail)
  b <- beliefs(nn, kk, rho, eta)
  X <- state_features(b$m, nn, b$v, aa, av)
  fit <- NULL
  L_old <- 0
  capped <- 0
  for (iterations in seq_len(max_iter)) {
    ev <- batched_ev(nn, kk, aa, rho, eta, av, fit)
    L <- lse_rows(aa * b$m + beta * ev, av) - current_info_value(b$m, aa, Inf, beta, av)
    fit <- fitter(X, L, fit)
    capped <- capped + fit$capped
    change <- max(abs(L - L_old)) / max(sd(L), 1e-8)
    L_old <- L
    if (change < tol) break
  }
  list(fits = list(fit), rho = rho, eta = eta, beta = beta, n_solve = Inf, iterations = iterations,
       converged = change < tol, capped_share = capped / iterations, alpha = alpha, successor = at[, 2])
}

## error of the approximation against one more Bellman step
bellman_error <- function(sol, n, k, alpha, avail) {
  b <- beliefs(n, k, sol$rho, sol$eta)
  ev <- batched_ev(n, k, alpha, sol$rho, sol$eta, avail, sol$fits[[1]])
  target <- lse_rows(alpha * b$m + beta * ev, avail) - current_info_value(b$m, alpha, Inf, beta, avail)
  pred <- predict_net(sol$fits[[1]], state_features(b$m, n, b$v, alpha, avail))
  c(rmse = sqrt(mean((pred - target)^2)), sd = sd(target))
}

## A7's estimate with the given approximator; held-out states are successors of
## the training referrals through a surgeon other than the one used in training
estimate_check <- function(sim, fitter, n_train = 4000) {
  myopic <- fit_clogit(belief_mean(sim), sim)
  alpha_grid <- if (myopic$alpha < 0.05) seq(0, 0.1, length.out = 7) else myopic$alpha * seq(0.5, 2, length.out = 7)
  rows <- round(seq(1, nrow(sim$n), length.out = min(n_train, nrow(sim$n))))
  n0 <- sim$n[rows, , drop = FALSE]
  k0 <- sim$k[rows, , drop = FALSE]
  av0 <- sim$avail[rows, , drop = FALSE]
  sol <- solve_check(n0, k0, range(alpha_grid), sim$rho, sim$eta, av0, fitter)
  fit <- profile_alpha(sim, alpha_grid, myopic, function(alpha) lapply(alpha, function(a) fitted_ev(sol, sim$n, sim$k, sim$t_made, a, sim$avail)))
  other <- av0
  other[cbind(seq_along(rows), sol$successor)] <- FALSE
  ok <- rowSums(other) > 0
  at <- cbind(seq_len(sum(ok)), max.col(matrix(runif(sum(ok) * ncol(n0)), sum(ok)) * other[ok, , drop = FALSE], ties.method = "first"))
  nh <- n0[ok, , drop = FALSE]
  kh <- k0[ok, , drop = FALSE]
  kh[at] <- kh[at] + rbinom(sum(ok), 1, beliefs(nh, kh, sim$rho, sim$eta)$m[at])
  nh[at] <- nh[at] + 1
  held <- bellman_error(sol, nh, kh, sol$alpha[ok], av0[ok, , drop = FALSE])
  c(fit, list(sol = sol, myopic_alpha = myopic$alpha, holdout_rmse = held[["rmse"]], holdout_sd = held[["sd"]]))
}

## outer-product and PCP-clustered standard errors of distance and familiarity
cluster_se <- function(est, sim) {
  ev <- fitted_ev(est$sol, sim$n, sim$k, sim$t_made, est$alpha, sim$avail)
  U <- est$alpha * belief_mean(sim) + static_utility(sim, est$kappa, est$pi, est$xi) + beta * ev
  U[!sim$avail] <- -Inf
  Y <- matrix(0, nrow(U), sim$J)
  Y[cbind(seq_len(nrow(U)), sim$choice)] <- 1
  R <- Y - row_softmax(U)
  S <- cbind(sapply(fam_design(sim$n, sim$fam_form), function(Xb) rowSums(R * Xb)), rowSums(R * sim$dist), R[, -1, drop = FALSE])
  colnames(S) <- c(paste0("fmly_np_", fmly_levels), "diff_dist", sim$alts[-1])
  S <- S[, colSums(abs(S)) > 0, drop = FALSE]
  H_inv <- tryCatch(solve(crossprod(S)), error = function(e) NULL)
  if (is.null(H_inv)) return(tibble())
  Sc <- rowsum(S, sim$pcp)
  tibble(coef_name = colnames(S), se_opg = sqrt(pmax(diag(H_inv), 0)), se_cluster = sqrt(pmax(diag(H_inv %*% crossprod(Sc) %*% H_inv), 0))) %>%
    filter(coef_name %in% c("diff_dist", paste0("fmly_np_", fmly_levels)))
}

## a resample of the market's PCPs with replacement, each copy its own PCP
boot_draw <- function(d) {
  tibble(Practice_ID = sample(unique(d$Practice_ID), replace = TRUE)) %>%
    mutate(copy = row_number()) %>%
    inner_join(d, by = "Practice_ID", relationship = "many-to-many") %>%
    mutate(Practice_ID = copy, casevar = paste(copy, casevar))
}

## Markets --------------------------------------------------------------------

check_file <- file.path(results_path, "FitCheck_FWD.csv")
se_file <- file.path(results_path, "FitCheck_FWD_SE.csv")
boot_file <- file.path(results_path, "FitCheck_FWD_Boot.csv")

## two small, two median, and two large markets among those A7 estimated at eta = 1
conv <- read_csv(file.path(results_path, "Convergence_FWD.csv"), show_col_types = FALSE) %>%
  filter(eta == 1, rc == 0, converged == 1) %>%
  arrange(cases)
pos <- round(nrow(conv) * c(0.1, 0.5, 0.9))
markets <- tibble(hrr = conv$hrr[c(pos, pos + 1)], size_group = rep(c("small", "median", "large"), 2))
boot_markets <- conv$hrr[pos[1:2]]

## A7's alpha for the same markets, from its coefficient blocks
alpha_a7 <- read_dta(file.path(results_path, "StructureForwardHRR_CoefFull_rhobar.dta")) %>%
  mutate(block = cumsum(coef_name == "hrr")) %>%
  group_by(block) %>%
  summarize(hrr = coef_val[coef_name == "hrr"], eta = coef_val[coef_name == "eta"], alpha_a7 = coef_val[coef_name == "belief_s"]) %>%
  filter(eta == 1) %>%
  group_by(hrr) %>%
  slice_tail(n = 1) %>%
  ungroup() %>%
  select(hrr, alpha_a7)

checks <- if (file.exists(check_file)) list(read_csv(check_file, show_col_types = FALSE)) else list()
ses <- if (file.exists(se_file)) list(read_csv(se_file, show_col_types = FALSE)) else list()
boots <- if (file.exists(boot_file)) list(read_csv(boot_file, show_col_types = FALSE)) else list()
done <- bind_rows(checks)

for (i in markets$hrr) {
  if (nrow(done) && any(done$hrr == i)) next
  d <- read_dta(file.path(data_path, sprintf("EstData_HRR%d.dta", i))) %>%
    select(Practice_ID, Specialist_ID, choice, referral, casevar, pair_patients_run, pair_success_run, diff_dist, Year, rho, hrr)
  sim <- market_data(d, 1)
  size_group <- markets %>% filter(hrr == i) %>% pull(size_group)
  a7 <- alpha_a7 %>% filter(hrr == i) %>% pull(alpha_a7)
  for (a in seq_len(nrow(approximators))) {
    method <- approximators$method[a]
    units <- approximators$units[a]
    decay <- approximators$decay[a]
    t0 <- Sys.time()
    set.seed(1000 * i + 1)
    est <- estimate_check(sim, fitter_for(method, units, decay))
    checks[[length(checks) + 1]] <- tibble(hrr = i, size_group = size_group, cases = nrow(sim$n), surgeons = sim$surgeons,
                                           method = method, units = units, decay = decay, alpha_a7 = a7, alpha = est$alpha,
                                           myopic_alpha = est$myopic_alpha, edge = est$edge, pi = est$pi, ll = est$ll,
                                           passes = est$sol$iterations, solve_converged = as.numeric(est$sol$converged),
                                           capped_share = est$sol$capped_share, train_rmse = est$sol$fits[[1]]$rmse,
                                           train_sd = est$sol$fits[[1]]$sd_y, holdout_rmse = est$holdout_rmse, holdout_sd = est$holdout_sd,
                                           minutes = as.numeric(Sys.time() - t0, units = "mins")) %>%
      bind_cols(as_tibble_row(setNames(est$kappa, paste0("fmly_np_", fmly_levels))))
    if (method == "net" && units == 16 && decay == 1e-3) ses[[length(ses) + 1]] <- cluster_se(est, sim) %>% mutate(hrr = i, .before = 1)
    cat(sprintf("HRR %d %s %s %s: alpha %.3f (A7 %.3f), holdout rmse %.3g\n", i, method, units, decay, est$alpha, a7, est$holdout_rmse))
  }
  if (i %in% boot_markets) {
    for (b in 1:20) {
      set.seed(5000 + b)
      est <- estimate_check(market_data(boot_draw(d), 1), net_fitter(16, 1e-3))
      boots[[length(boots) + 1]] <- tibble(hrr = i, draw = b, alpha = est$alpha, pi = est$pi, edge = est$edge) %>%
        bind_cols(as_tibble_row(setNames(est$kappa, paste0("fmly_np_", fmly_levels))))
      cat(sprintf("HRR %d bootstrap %d: alpha %.3f\n", i, b, est$alpha))
    }
  }
  write_csv(bind_rows(checks), check_file, na = "")
  write_csv(bind_rows(ses), se_file, na = "")
  write_csv(bind_rows(boots), boot_file, na = "")
}

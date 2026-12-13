## The data are estimated with the stationary solve (n_solve = Inf). On
## five-surgeon datasets this compares it with the finite-horizon solve by
## backward induction over 80 referrals (0.95^80 = 0.017 of the weight is
## beyond the horizon), which is the version checked against the exact DP
## in 1-3. Five datasets at the paper's two estimates and at alpha = 4
## with failure rate 0.3, where learning matters.

configs <- bind_rows(tibble(alpha = c(0.2, 0.4), eta = c(1, 5), base_failure = 0.09),
                     tibble(alpha = 4, eta = 1, base_failure = 0.3)) %>%
  expand_grid(rep = 1:5) %>%
  mutate(seed = 70000 + row_number())

enum <- enumerate_states(24, list(seq_len(5)))

results <- pmap(configs, function(alpha, eta, base_failure, rep, seed) {
  sim <- simulate_market(enum = enum, n_t = 20, n_types = 10, pcps_per_type = 50, alpha = alpha, eta = eta,
                         beta = 0.95, kappa = kappa_true[[as.character(eta)]], pi = pi_true, xi_sd = 0.25,
                         dist_mean = 20, dist_sd = 5, base_failure_rate = base_failure, seed = seed)
  myopic <- fit_myopic(sim)
  alpha_grid <- max(myopic$alpha, 0.1) * seq(0.5, 2, length.out = 7)
  sim_fin <- sim
  sim_fin$n_solve <- 80
  sim_fin$t_made <- rep(0, nrow(sim$n))
  fin <- fit_fitted(sim_fin, alpha_grid, myopic)
  sim_inf <- sim
  sim_inf$n_solve <- Inf
  inf <- fit_fitted(sim_inf, alpha_grid, myopic)
  present <- seq_along(sim$kappa) %in% fam_bin(sim$n)
  ev_fin <- fitted_ev(fin$sol, sim$n, sim$k, sim_fin$t_made, alpha)
  ev_inf <- fitted_ev(inf$sol, sim$n, sim$k, sim$t_made, alpha)
  dev <- function(ev) ev - rowMeans(ev)
  out <- tibble(alpha = alpha, eta = eta, base_failure = base_failure, rep = rep,
                alpha_myopic = myopic$alpha, alpha_finite = fin$alpha, alpha_stationary = inf$alpha,
                kappa_dev_finite = mean((fin$kappa - sim$kappa)[present]), kappa_dev_stationary = mean((inf$kappa - sim$kappa)[present]),
                ev_cor = cor(as.vector(dev(ev_fin)), as.vector(dev(ev_inf))),
                ev_rmse = sqrt(mean((dev(ev_fin) - dev(ev_inf))^2)), ev_sd_finite = sd(dev(ev_fin)),
                passes = inf$sol$iterations, converged = inf$sol$converged)
  cat(sprintf("stationary alpha %g eta %g rep %d: finite %.3f stationary %.3f, %d passes\n",
              alpha, eta, rep, fin$alpha, inf$alpha, inf$sol$iterations))
  out
}) %>%
  bind_rows()

write_csv(results, "analysis/simulation/forward-looking/results-stationary.csv")
results %>%
  group_by(alpha, eta, base_failure) %>%
  summarize(across(c(alpha_myopic, alpha_finite, alpha_stationary, kappa_dev_finite, kappa_dev_stationary, ev_cor, ev_rmse, ev_sd_finite, passes), mean),
            n = n(), .groups = "drop") %>%
  write_csv("analysis/simulation/forward-looking/summary-stationary.csv")

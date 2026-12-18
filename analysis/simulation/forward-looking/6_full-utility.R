## Datasets generated with the full utility in the continuation value: five surgeons in two blocks (2 and 3) that share
## a fixed effect and, for each PCP type, a distance. Solved over 20 referrals, 16 simulated. Compares the myopic
## estimator, the fitted DP with alpha*m only (current A7), and the fitted DP with the full utility.
## No PCP reaches 16 referrals to one surgeon in the data, so 16+ shares the 11-15 coefficient in both the
## generating process and the estimator.

n_t <- 16
n_solve <- 20
configs <- bind_rows(tibble(alpha = c(0.2, 0.4), eta = c(1, 5), base_failure = 0.09),
                     tibble(alpha = 4, eta = 1, base_failure = 0.3)) %>%
  expand_grid(rep = 1:10) %>%
  mutate(seed = 80000 + row_number())

enum <- enumerate_states(n_solve, list(1:2, 3:5))

out_file <- "analysis/simulation/forward-looking/results-full.csv"
if (file.exists(out_file)) file.remove(out_file)
results <- pmap(configs, function(alpha, eta, base_failure, rep, seed) {
  t0 <- Sys.time()
  sim <- simulate_market_full(enum, n_t, n_types = 10, pcps_per_type = 50, alpha = alpha, eta = eta, beta = 0.95,
                              kappa = replace(kappa_true[[as.character(eta)]], 9, kappa_true[[as.character(eta)]][8]), pi = pi_true, xi_sd = 0.25,
                              dist_mean = 20, dist_sd = 5, base_failure_rate = base_failure, seed = seed)
  myopic <- fit_myopic(sim)
  alpha_grid <- max(myopic$alpha, 0.1) * seq(0.5, 2, length.out = 7)
  set.seed(seed)
  am_only <- fit_fitted(sim, alpha_grid, myopic)
  set.seed(seed)
  full <- fit_fitted_full(sim, alpha_grid, myopic)
  present <- seq_along(sim$kappa) %in% fam_bin(sim$n)
  row <- function(name, f) {
    tibble(estimator = name, alpha_hat = f$alpha, kappa_dev = mean((f$kappa - sim$kappa)[present]), pi_hat = f$pi,
           xi_dev = mean(abs(f$xi - sim$xi[-1])), edge = if (is.null(f$edge)) NA_real_ else f$edge,
           passes = if (is.null(f$passes)) NA_real_ else f$passes,
           converged = if (is.null(f$converged)) NA else f$converged)
  }
  out <- bind_rows(row("myopic", myopic), row("fitted_am", am_only), row("fitted_full", full)) %>%
    mutate(alpha = alpha, eta = eta, base_failure = base_failure, rep = rep, .before = 1) %>%
    mutate(ev_to_m = sim$ev_spread / sim$m_spread, top_share = sim$top_share, network = sim$network, chosen_dist = sim$chosen_dist)
  cat(sprintf("alpha %g eta %g rep %d: myopic %.3f, alpha*m %.3f, full %.3f, %.1f min\n", alpha, eta, rep,
              myopic$alpha, am_only$alpha, full$alpha, as.numeric(Sys.time() - t0, units = "mins")))
  write_csv(out, out_file, append = file.exists(out_file))
  out
}) %>%
  bind_rows()

results %>%
  group_by(alpha, eta, base_failure, rep) %>%
  mutate(diff_alpha = alpha_hat - alpha_hat[estimator == "myopic"]) %>%
  group_by(alpha, eta, base_failure, estimator) %>%
  summarize(mean_alpha_hat = mean(alpha_hat), sd_alpha_hat = sd(alpha_hat), se_diff = sd(diff_alpha) / sqrt(n()),
            diff_alpha = mean(diff_alpha), kappa_dev = mean(kappa_dev), pi_hat = mean(pi_hat), xi_dev = mean(xi_dev),
            n_edge = sum(edge, na.rm = TRUE), passes = mean(passes), converged = mean(converged),
            ev_to_m = mean(ev_to_m), top_share = mean(top_share), network = mean(network), n = n(), .groups = "drop") %>%
  write_csv("analysis/simulation/forward-looking/summary-full.csv")

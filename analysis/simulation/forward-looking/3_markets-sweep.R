## five-surgeon datasets across the value of experimenting, which rises with
## the quality weight alpha and with how informative an outcome is, set by
## the mean success rate across surgeons (0.9 is close to the data's, 0.7
## makes outcomes mixed). Neither axis is tied to the estimates: alpha runs
## from 0.5 to 8 and both success rates use the data's dispersion of 0.03
## across surgeons, eta = 1, 20 referrals per PCP, ten datasets per cell,
## with the exact DP as the benchmark. The continuation spread relative to
## the belief spread (ev_to_m) measures the exploration value each cell
## generates.

n_t <- 20
n_solve <- 24
xi_sd <- 0.25
dist_mean <- 20
dist_sd <- 5

configs <- expand_grid(J = 5, base_failure = c(0.1, 0.3), alpha = c(0.5, 1, 2, 4, 8), eta = 1, rep = 1:10) %>%
  mutate(seed = 60000 + row_number())

enum <- enumerate_states(n_solve, list(seq_len(5)))

if (file.exists("analysis/simulation/forward-looking/results-sweep.csv")) file.remove("analysis/simulation/forward-looking/results-sweep.csv")
results <- pmap(configs, function(J, base_failure, alpha, eta, rep, seed) {
  t0 <- Sys.time()
  sim <- simulate_market(enum = enum, n_t = n_t, n_types = 10, pcps_per_type = 50, alpha = alpha, eta = eta,
                         beta = 0.95, kappa = kappa_true[["1"]], pi = pi_true, xi_sd = xi_sd,
                         dist_mean = dist_mean, dist_sd = dist_sd, base_failure_rate = base_failure, seed = seed)
  out <- estimate_all(sim) %>%
    mutate(J = J, base_failure = base_failure, alpha = alpha, eta = eta, rep = rep, .before = 1) %>%
    mutate(ev_spread = sim$ev_spread, ev_res_spread = sim$ev_res_spread, m_spread = sim$m_spread,
           top_share = sim$top_share, network = sim$network, chosen_dist = sim$chosen_dist)
  cat(sprintf("sweep J %d failure %g alpha %g eta %g rep %d: %.1f min\n", J, base_failure, alpha, eta, rep,
              as.numeric(Sys.time() - t0, units = "mins")))
  write_csv(out, "analysis/simulation/forward-looking/results-sweep.csv",
            append = file.exists("analysis/simulation/forward-looking/results-sweep.csv"))
  out
}) %>%
  bind_rows()

results %>%
  group_by(J, base_failure, alpha, eta, rep) %>%
  mutate(diff_alpha = alpha_hat - alpha_hat[estimator == "myopic"]) %>%
  group_by(J, base_failure, alpha, eta, estimator) %>%
  summarize(mean_alpha_hat = mean(alpha_hat), sd_alpha_hat = sd(alpha_hat),
            se_mean = sd(alpha_hat) / sqrt(n()),
            se_diff = sd(diff_alpha) / sqrt(n()), diff_alpha = mean(diff_alpha),
            kappa_dev = mean(kappa_dev), kappa_abs = mean(kappa_abs), pi_hat = mean(pi_hat), xi_dev = mean(xi_dev),
            n_edge = sum(dp_edge, na.rm = TRUE), seconds = mean(seconds),
            ev_to_m = mean(ev_spread / m_spread), ev_res_to_m = mean(ev_res_spread / m_spread),
            top_share = mean(top_share), network = mean(network), chosen_dist = mean(chosen_dist), n = n(), .groups = "drop") %>%
  write_csv("analysis/simulation/forward-looking/summary-sweep.csv")

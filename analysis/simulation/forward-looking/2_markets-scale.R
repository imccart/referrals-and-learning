## datasets at the data's choice-set size: 57 surgeons (the mean choice set),
## 1,000 PCPs in ten distance types, 16 referrals per PCP with the problem
## solved over 20 so the PCP anticipates four more at the last one. The
## state of the quality-learning problem does not grow with the number of
## surgeons once they outnumber the referrals, so the exact solution
## generates these datasets and is the benchmark, as at five surgeons. The
## paper's two estimates plus one high quality weight where forward-looking
## behavior matters, five replications each.

n_t <- 16
n_solve <- 20
J <- 57
## distance and fixed-effect spreads set so that a PCP uses about ten
## surgeons over the referrals, as in the data
xi_sd <- 0.5
dist_mean <- 20
dist_sd <- 12

enum <- enumerate_states(n_solve, list(seq_len(J)))

configs <- expand_grid(J = J, tibble(alpha = c(0.2, 0.4, 4), eta = c(1, 5, 1)), rep = 1:5) %>%
  mutate(seed = 40000 + row_number())

if (file.exists("analysis/simulation/forward-looking/results-scale.csv")) file.remove("analysis/simulation/forward-looking/results-scale.csv")
results <- pmap(configs, function(J, alpha, eta, rep, seed) {
  t0 <- Sys.time()
  sim <- simulate_market(enum = enum, n_t = n_t, n_types = 10, pcps_per_type = 100, alpha = alpha, eta = eta,
                         beta = 0.95, kappa = kappa_true[[as.character(eta)]], pi = pi_true, xi_sd = xi_sd,
                         dist_mean = dist_mean, dist_sd = dist_sd, seed = seed)
  out <- estimate_all(sim) %>%
    mutate(J = J, alpha = alpha, eta = eta, rep = rep, .before = 1) %>%
    mutate(ev_spread = sim$ev_spread, ev_res_spread = sim$ev_res_spread, m_spread = sim$m_spread,
           top_share = sim$top_share, network = sim$network, chosen_dist = sim$chosen_dist)
  cat(sprintf("scale J %d alpha %g eta %g rep %d: %.1f min\n", J, alpha, eta, rep,
              as.numeric(Sys.time() - t0, units = "mins")))
  write_csv(out, "analysis/simulation/forward-looking/results-scale.csv",
            append = file.exists("analysis/simulation/forward-looking/results-scale.csv"))
  out
}) %>%
  bind_rows()

results %>%
  group_by(J, alpha, eta, rep) %>%
  mutate(diff_alpha = alpha_hat - alpha_hat[estimator == "myopic"]) %>%
  group_by(J, alpha, eta, estimator) %>%
  summarize(mean_alpha_hat = mean(alpha_hat), sd_alpha_hat = sd(alpha_hat),
            se_mean = sd(alpha_hat) / sqrt(n()),
            se_diff = sd(diff_alpha) / sqrt(n()), diff_alpha = mean(diff_alpha),
            kappa_dev = mean(kappa_dev), kappa_abs = mean(kappa_abs), pi_hat = mean(pi_hat), xi_dev = mean(xi_dev),
            n_edge = sum(dp_edge, na.rm = TRUE), seconds = mean(seconds),
            ev_to_m = mean(ev_spread / m_spread), ev_res_to_m = mean(ev_res_spread / m_spread),
            top_share = mean(top_share), network = mean(network), chosen_dist = mean(chosen_dist), n = n(), .groups = "drop") %>%
  write_csv("analysis/simulation/forward-looking/summary-scale.csv")

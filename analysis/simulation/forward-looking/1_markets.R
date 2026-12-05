## datasets of 5 surgeons at the paper's two estimates, 20 referrals per PCP,
## beta = 0.95 per referral, ten PCP types of 50 PCPs, twenty replications.
## The dynamic problem is solved over 24 referrals and the first 20 simulated,
## so the PCP anticipates further referrals at every simulated choice

n_t <- 20
n_solve <- 24
## surgeon fixed effects and distances are drawn tighter than the data's spreads
## so that referrals are not locked onto one surgeon: with these values the top
## surgeon takes about 64% of a PCP's referrals, a PCP uses about 3 of the 5
## surgeons, and the mean distance of chosen surgeons is 17 miles
xi_sd <- 0.25
dist_mean <- 20
dist_sd <- 5

configs <- expand_grid(J = 5, tibble(alpha = c(0.2, 0.4), eta = c(1, 5)), rep = 1:20) %>%
  mutate(seed = 30000 + row_number())

## surgeons are interchangeable in the quality-learning problem, so the state
## space is one block
enum <- enumerate_states(n_solve, list(seq_len(5)))

## each replication's rows are appended as it finishes, so a partial run is usable
if (file.exists("analysis/simulation/forward-looking/results.csv")) file.remove("analysis/simulation/forward-looking/results.csv")
results <- pmap(configs, function(J, alpha, eta, rep, seed) {
  t0 <- Sys.time()
  sim <- simulate_market(enum = enum, n_t = n_t, n_types = 10, pcps_per_type = 50, alpha = alpha, eta = eta,
                         beta = 0.95, kappa = kappa_true[[as.character(eta)]], pi = pi_true, xi_sd = xi_sd,
                         dist_mean = dist_mean, dist_sd = dist_sd, seed = seed)
  out <- estimate_all(sim) %>%
    mutate(J = J, alpha = alpha, eta = eta, rep = rep, .before = 1) %>%
    mutate(ev_spread = sim$ev_spread, ev_res_spread = sim$ev_res_spread, m_spread = sim$m_spread,
           top_share = sim$top_share, network = sim$network, chosen_dist = sim$chosen_dist)
  cat(sprintf("J %d alpha %g eta %g rep %d: %.1f min\n", J, alpha, eta, rep,
              as.numeric(Sys.time() - t0, units = "mins")))
  write_csv(out, "analysis/simulation/forward-looking/results.csv",
            append = file.exists("analysis/simulation/forward-looking/results.csv"))
  out
}) %>%
  bind_rows()

## the comparison across estimators is paired within a replication: diff_* is
## the estimator's alpha minus the myopic alpha on the same market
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
  write_csv("analysis/simulation/forward-looking/summary.csv")

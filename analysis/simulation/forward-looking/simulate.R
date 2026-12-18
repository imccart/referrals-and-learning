## A market of J surgeons, each with a success rate and a fixed effect, and
## n_types PCP types that differ in their distances to the surgeons. Every PCP
## refers n_t patients in sequence, choosing with logit shocks on
## alpha*m + f(e) + pi*d + xi + beta*EV, with EV the exact continuation value
## of the quality-learning problem (dp.R); familiarity, distance, and fixed
## effects are flow utility only. The problem is solved over the
## enumeration's horizon, which can be longer than the n_t referrals
## simulated, so the PCP at the last simulated referral still anticipates
## referrals to come. Distances are gamma with the given mean and SD, capped
## at 75 miles. Surgeons' failure rates are beta with the given mean and SD,
## so a wide dispersion stays inside (0, 1), and the prior mean is their mean
## success rate.

simulate_market <- function(enum, n_t, n_types, pcps_per_type, alpha, eta, beta, kappa, pi, xi_sd, dist_mean, dist_sd,
                            base_failure_rate = 0.09, failure_sd = 0.03, fam_form = "bins", seed = NULL) {
  if (!is.null(seed)) set.seed(seed)
  J <- enum$J
  stopifnot(n_t <= enum$n_t)
  shape_total <- base_failure_rate * (1 - base_failure_rate) / failure_sd^2 - 1
  q <- 1 - pmin(pmax(rbeta(J, base_failure_rate * shape_total, (1 - base_failure_rate) * shape_total), 0.001), 0.999)
  rho <- mean(q)
  xi <- rnorm(J, 0, xi_sd)
  xi <- xi - xi[1]
  dist_type <- matrix(pmin(rgamma(n_types * J, shape = (dist_mean / dist_sd)^2, rate = dist_mean / dist_sd^2), 75), n_types, J)
  type <- rep(seq_len(n_types), each = pcps_per_type)
  n_pcp <- length(type)
  sol <- solve_dp(enum, alpha, rho, eta, beta)
  static <- pi * dist_type[type, ] + matrix(xi, n_pcp, J, byrow = TRUE)

  n_mat <- matrix(0L, n_pcp, J)
  k_mat <- matrix(0L, n_pcp, J)
  obs_n <- matrix(0L, n_pcp * n_t, J)
  obs_k <- matrix(0L, n_pcp * n_t, J)
  obs_choice <- integer(n_pcp * n_t)
  ev_sd <- numeric(n_t)
  ev_res_sd <- numeric(n_t)
  m_sd <- numeric(n_t)
  for (t in seq_len(n_t)) {
    rows <- (t - 1) * n_pcp + seq_len(n_pcp)
    m <- (rho * eta + k_mat) / (eta + n_mat)
    ev <- beta * dp_ev(sol, n_mat, k_mat)[, , 1]
    ev_res <- matrix(ave(as.vector(ev), as.vector(fam_bin(n_mat)), FUN = function(x) x - mean(x)), n_pcp)
    ev_sd[t] <- sd(ev - rowMeans(ev))
    ev_res_sd[t] <- sd(ev_res - rowMeans(ev_res))
    m_sd[t] <- sd(alpha * m - rowMeans(alpha * m))
    P <- row_softmax(alpha * m + fam_term(n_mat, kappa, fam_form) + static + ev)
    j <- max.col(runif(n_pcp) < t(apply(P, 1, cumsum)), ties.method = "first")
    success <- rbinom(n_pcp, 1, q[j])
    obs_n[rows, ] <- n_mat
    obs_k[rows, ] <- k_mat
    obs_choice[rows] <- j
    idx <- cbind(seq_len(n_pcp), j)
    n_mat[idx] <- n_mat[idx] + 1L
    k_mat[idx] <- k_mat[idx] + success
  }
  obs_type <- rep(type, n_t)
  list(n = obs_n, k = obs_k, choice = obs_choice, t_made = rep(0:(n_t - 1), each = n_pcp),
       type = obs_type, dist = dist_type[obs_type, ],
       dist_type = dist_type, n_types = n_types, xi = xi, q = q, rho = rho, eta = eta, beta = beta,
       kappa = kappa, fam_form = fam_form, pi = pi, J = J, n_t = n_t, n_solve = enum$n_t, n_pcp = n_pcp,
       enum = enum, sol = sol,
       ev_spread = mean(ev_sd), ev_res_spread = mean(ev_res_sd), m_spread = mean(m_sd),
       top_share = mean(apply(n_mat, 1, max) / n_t),
       network = mean(rowSums(n_mat > 0)),
       chosen_dist = mean(dist_type[cbind(obs_type, obs_choice)]))
}

## Full-utility market: surgeons in blocks that share a fixed effect and, for each PCP type, a distance, so the exact solve can group them; choices use the full utility in the flow and the continuation value
simulate_market_full <- function(enum, n_t, n_types, pcps_per_type, alpha, eta, beta, kappa, pi, xi_sd, dist_mean, dist_sd,
                                 base_failure_rate = 0.09, failure_sd = 0.03, fam_form = "bins", seed = NULL) {
  if (!is.null(seed)) set.seed(seed)
  J <- enum$J
  B <- enum$n_blocks
  stopifnot(n_t <= enum$n_t)
  shape_total <- base_failure_rate * (1 - base_failure_rate) / failure_sd^2 - 1
  q <- 1 - pmin(pmax(rbeta(J, base_failure_rate * shape_total, (1 - base_failure_rate) * shape_total), 0.001), 0.999)
  rho <- mean(q)
  xi_block <- c(0, rnorm(B - 1, 0, xi_sd))
  xi <- xi_block[enum$block_of]
  dist_block <- matrix(pmin(rgamma(n_types * B, shape = (dist_mean / dist_sd)^2, rate = dist_mean / dist_sd^2), 75), n_types, B)
  dist_type <- dist_block[, enum$block_of, drop = FALSE]
  type <- rep(seq_len(n_types), each = pcps_per_type)
  n_pcp <- length(type)
  ## one exact solve per PCP type, since distance differs by type
  sols <- lapply(seq_len(n_types), function(tau) {
    solve_dp(enum, alpha, rho, eta, beta, static = pi * dist_block[tau, ] + xi_block, kappa = kappa, fam_form = fam_form)
  })
  static <- pi * dist_type[type, , drop = FALSE] + matrix(xi, n_pcp, J, byrow = TRUE)

  n_mat <- matrix(0L, n_pcp, J)
  k_mat <- matrix(0L, n_pcp, J)
  obs_n <- matrix(0L, n_pcp * n_t, J)
  obs_k <- matrix(0L, n_pcp * n_t, J)
  obs_choice <- integer(n_pcp * n_t)
  ev <- matrix(0, n_pcp, J)
  ev_sd <- numeric(n_t)
  m_sd <- numeric(n_t)
  for (t in seq_len(n_t)) {
    rows <- (t - 1) * n_pcp + seq_len(n_pcp)
    m <- (rho * eta + k_mat) / (eta + n_mat)
    for (tau in seq_len(n_types)) {
      r <- which(type == tau)
      ev[r, ] <- beta * matrix(dp_ev(sols[[tau]], n_mat[r, , drop = FALSE], k_mat[r, , drop = FALSE])[, , 1], length(r))
    }
    ev_sd[t] <- sd(ev - rowMeans(ev))
    m_sd[t] <- sd(alpha * m - rowMeans(alpha * m))
    P <- row_softmax(alpha * m + fam_term(n_mat, kappa, fam_form) + static + ev)
    j <- max.col(runif(n_pcp) < t(apply(P, 1, cumsum)), ties.method = "first")
    success <- rbinom(n_pcp, 1, q[j])
    obs_n[rows, ] <- n_mat
    obs_k[rows, ] <- k_mat
    obs_choice[rows] <- j
    idx <- cbind(seq_len(n_pcp), j)
    n_mat[idx] <- n_mat[idx] + 1L
    k_mat[idx] <- k_mat[idx] + success
  }
  obs_type <- rep(type, n_t)
  list(n = obs_n, k = obs_k, choice = obs_choice, t_made = rep(0:(n_t - 1), each = n_pcp),
       type = obs_type, dist = dist_type[obs_type, ], dist_type = dist_type, n_types = n_types,
       xi = xi, q = q, rho = rho, eta = eta, beta = beta, alpha = alpha, kappa = kappa, fam_form = fam_form, pi = pi,
       J = J, n_t = n_t, n_solve = enum$n_t, n_pcp = n_pcp, enum = NULL, sols = sols,
       ev_spread = mean(ev_sd), m_spread = mean(m_sd),
       top_share = mean(apply(n_mat, 1, max) / n_t), network = mean(rowSums(n_mat > 0)),
       chosen_dist = mean(dist_type[cbind(obs_type, obs_choice)]))
}

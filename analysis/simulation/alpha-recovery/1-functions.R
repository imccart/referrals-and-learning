## Simulation of one market and the myopic estimate on it. The generating
## utility is alpha*m + pi*d + f(e) + xi_j + a logit shock, with m the belief
## mean, d distance to the nearest specialist, f(e) familiarity by referral-
## count bin (0, 1, 2, 3, 4, 5, 6-7, 8+), and xi_j the specialist effect.
## The estimator is the same conditional logit, term for term: alpha by the
## Fader-Pratt iteration on m, pi on d, one coefficient per familiarity bin
## above the first, and a dummy per specialist.

## familiarity bin of a referral count, 1 for none, 8 for eight or more
fmly_bin <- function(e) {
  idx <- pmin(e + 1L, 8L)
  idx[e >= 6 & e <= 7] <- 7L
  idx
}

## one market: specialists' failure rates and effects, PCPs' distances, then
## referrals year by year, with the burn-in years building each PCP's
## histories and only the estimation years recorded
simulate_market <- function(
    n_pcp = 50,
    n_spec = 10,
    n_years = 6,
    burnin_years = 10,
    refs_per_pcp_year = 15,
    base_failure_rate = 0.09,
    failure_sd = 0.03,
    true_alpha = 0.20,
    true_pi = -0.07,
    true_kappa = c(0, 1.1, 1.4, 1.7, 1.9, 2.0, 2.2, 2.4),
    eta = 1,
    seed = NULL
) {
  if (!is.null(seed)) set.seed(seed)

  ## Specialist qualities
  fail_rates <- pmin(pmax(rnorm(n_spec, base_failure_rate, failure_sd), 0.001), 0.999)
  success_rates <- 1 - fail_rates

  ## Specialist FEs
  xi <- rnorm(n_spec, 0, 0.5)

  ## Distances
  distances <- matrix(rexp(n_pcp * n_spec, rate = 0.05), nrow = n_pcp, ncol = n_spec)
  min_dist <- apply(distances, 1, min)
  diff_dist <- distances - min_dist

  ## Prior
  rho <- mean(success_rates)

  ## Running variables
  e_mat <- matrix(0L, nrow = n_pcp, ncol = n_spec)
  y_mat <- matrix(0L, nrow = n_pcp, ncol = n_spec)

  total_years <- burnin_years + n_years

  ## Pre-allocate storage for estimation-period records only
  max_records <- n_pcp * refs_per_pcp_year * n_years * 2
  rec_pcp <- integer(max_records)
  rec_spec <- integer(max_records)
  rec_year <- integer(max_records)
  rec_e <- integer(max_records)
  rec_y <- integer(max_records)
  rec_success <- integer(max_records)
  idx <- 0L

  ## Snapshot of state at start of estimation (filled after burn-in)
  e_mat_init <- NULL
  y_mat_init <- NULL

  for (yr in 1:total_years) {
    ## Snapshot state at end of burn-in
    if (yr == burnin_years + 1 && is.null(e_mat_init)) {
      e_mat_init <- e_mat
      y_mat_init <- y_mat
    }

    for (i in 1:n_pcp) {
      n_refs <- rpois(1, refs_per_pcp_year)
      if (n_refs == 0) next

      for (ref in 1:n_refs) {
        ## Beliefs
        m <- (rho * eta + y_mat[i, ]) / (eta + e_mat[i, ])

        ## Familiarity
        fmly_val <- true_kappa[fmly_bin(e_mat[i, ])]

        ## Utility
        v <- true_alpha * m + true_pi * diff_dist[i, ] + fmly_val + xi

        ## MNL probabilities
        v <- v - max(v)
        exp_v <- exp(v)
        prob <- exp_v / sum(exp_v)

        ## Choice
        j <- sample.int(n_spec, 1L, prob = prob)

        ## Outcome
        success <- rbinom(1L, 1L, success_rates[j])

        ## Only record estimation-period referrals
        if (yr > burnin_years) {
          idx <- idx + 1L
          rec_pcp[idx] <- i
          rec_spec[idx] <- j
          rec_year[idx] <- yr - burnin_years
          rec_e[idx] <- e_mat[i, j]
          rec_y[idx] <- y_mat[i, j]
          rec_success[idx] <- success
        }

        ## Update running variables (always, including burn-in)
        e_mat[i, j] <- e_mat[i, j] + 1L
        y_mat[i, j] <- y_mat[i, j] + success
      }
    }
  }

  ## Trim to actual size
  n <- idx
  chosen <- tibble(
    patient = 1:n,
    pcp = rec_pcp[1:n],
    spec_chosen = rec_spec[1:n],
    year = rec_year[1:n],
    e_chosen = rec_e[1:n],
    y_chosen = rec_y[1:n],
    success = rec_success[1:n]
  )

  ## Return list with everything needed for estimation
  list(
    chosen = chosen,
    e_mat = e_mat,
    y_mat = y_mat,
    e_mat_init = e_mat_init,
    y_mat_init = y_mat_init,
    diff_dist = diff_dist,
    xi = xi,
    success_rates = success_rates,
    fail_rates = fail_rates,
    rho = rho,
    n_pcp = n_pcp,
    n_spec = n_spec,
    params = list(
      true_alpha = true_alpha,
      true_pi = true_pi,
      true_kappa = true_kappa,
      eta = eta,
      base_failure_rate = base_failure_rate,
      failure_sd = failure_sd
    )
  )
}


## Build choice-level dataset for estimation from simulated data
## Uses a subsample of non-chosen alternatives for speed
build_choice_data <- function(sim, eta, n_alts = NULL) {
  chosen <- sim$chosen
  n_spec <- sim$n_spec
  rho <- sim$rho

  if (is.null(n_alts)) n_alts <- n_spec - 1  # full choice set

  ## For each patient, we need the state (e_ij, y_ij) at the time of choice.
  ## Initialize from burn-in state if available, then rebuild incrementally.

  n_pcp <- sim$n_pcp
  if (!is.null(sim$e_mat_init)) {
    e_state <- sim$e_mat_init
    y_state <- sim$y_mat_init
  } else {
    e_state <- matrix(0L, nrow = n_pcp, ncol = n_spec)
    y_state <- matrix(0L, nrow = n_pcp, ncol = n_spec)
  }

  n_patients <- nrow(chosen)

  ## Pre-allocate (each patient has 1 chosen + n_alts non-chosen)
  rows_per_patient <- min(n_alts + 1, n_spec)
  total_rows <- n_patients * rows_per_patient

  out_patient <- integer(total_rows)
  out_spec <- integer(total_rows)
  out_choice <- integer(total_rows)
  out_m <- numeric(total_rows)
  out_dist <- numeric(total_rows)
  out_fmly <- integer(total_rows)
  out_xi <- numeric(total_rows)
  row_idx <- 0L

  for (t in 1:n_patients) {
    i <- chosen$pcp[t]
    j_chosen <- chosen$spec_chosen[t]

    ## Non-chosen alternatives
    others <- setdiff(1:n_spec, j_chosen)
    if (length(others) > n_alts) {
      others <- sample(others, n_alts)
    }
    alts <- c(j_chosen, others)

    for (j in alts) {
      row_idx <- row_idx + 1L
      e_ij <- e_state[i, j]
      y_ij <- y_state[i, j]
      m_ij <- (rho * eta + y_ij) / (eta + e_ij)

      out_patient[row_idx] <- t
      out_spec[row_idx] <- j
      out_choice[row_idx] <- as.integer(j == j_chosen)
      out_m[row_idx] <- m_ij
      out_dist[row_idx] <- sim$diff_dist[i, j]
      out_fmly[row_idx] <- fmly_bin(e_ij)
      out_xi[row_idx] <- sim$xi[j]
    }

    ## Update state for chosen specialist
    e_state[i, j_chosen] <- e_state[i, j_chosen] + 1L
    y_state[i, j_chosen] <- y_state[i, j_chosen] + chosen$success[t]
  }

  ## Trim
  tibble(
    patient = out_patient[1:row_idx],
    spec = out_spec[1:row_idx],
    choice = out_choice[1:row_idx],
    m = out_m[1:row_idx],
    diff_dist = out_dist[1:row_idx],
    fmly_bin = out_fmly[1:row_idx],
    xi_true = out_xi[1:row_idx]
  )
}


## the myopic estimate by conditional logit, alpha by the Fader-Pratt
## iteration: at each step the belief mean enters scaled by the current alpha,
## and the fitted coefficient on it updates log alpha until it settles
estimate_alpha_clogit <- function(choice_data, max_iter = 200, tol = 1e-3) {

  ## Familiarity dummies
  for (b in 2:8) {
    choice_data[[paste0("fmly", b)]] <- as.integer(choice_data$fmly_bin == b)
  }

  ## Specialist FE dummies (omit spec 1 as reference)
  specs <- sort(unique(choice_data$spec))
  for (s in specs[-1]) {
    choice_data[[paste0("spec_fe_", s)]] <- as.integer(choice_data$spec == s)
  }
  spec_fe_vars <- paste0("spec_fe_", specs[-1])

  ## Fader-Pratt iteration
  ln_alpha <- 0

  for (iter in 1:max_iter) {
    alpha_current <- exp(ln_alpha)
    choice_data$alpha_m <- alpha_current * choice_data$m

    ## Build formula with specialist FEs
    fmly_vars <- paste0("fmly", 2:8)
    rhs <- paste(c("alpha_m", "diff_dist", fmly_vars, spec_fe_vars), collapse = " + ")
    fml <- as.formula(paste0("choice ~ ", rhs, " + strata(patient)"))

    fit <- tryCatch(
      clogit(fml, data = choice_data, method = "efron"),
      error = function(e) NULL
    )

    if (is.null(fit)) {
      return(list(alpha = NA, se = NA, pi = NA, converged = FALSE, iter = iter))
    }

    delta_hat <- coef(fit)["alpha_m"]
    delta_se <- tryCatch(sqrt(vcov(fit)["alpha_m", "alpha_m"]), error = function(e) NA)

    if (is.na(delta_hat)) {
      return(list(alpha = NA, se = NA, pi = NA, converged = FALSE, iter = iter))
    }

    ln_alpha_new <- ln_alpha + delta_hat - 1

    if (is.na(ln_alpha_new) || abs(ln_alpha_new - ln_alpha) < tol) {
      alpha_hat <- exp(ln_alpha_new)
      alpha_se <- alpha_hat * delta_se
      pi_hat <- coef(fit)["diff_dist"]
      return(list(
        alpha = alpha_hat,
        se = alpha_se,
        pi = pi_hat,
        converged = TRUE,
        iter = iter
      ))
    }

    ln_alpha <- ln_alpha_new
  }

  alpha_hat <- exp(ln_alpha)
  list(alpha = alpha_hat, se = NA, pi = NA, converged = FALSE, iter = max_iter)
}


## one replication: a market, its estimation dataset, and the estimate; a
## failed replication returns the row with missing estimates
run_one_replication <- function(rep_id, config, eta = 1, n_alts = 30) {
  tryCatch({
    sim <- simulate_market(
      n_pcp = config$n_pcp,
      n_spec = config$n_spec,
      n_years = config$n_years,
      burnin_years = if (!is.null(config$burnin_years)) config$burnin_years else 8,
      refs_per_pcp_year = config$refs_per_pcp_year,
      base_failure_rate = config$base_failure_rate,
      failure_sd = config$failure_sd,
      true_alpha = config$true_alpha,
      true_pi = config$true_pi,
      eta = eta,
      seed = rep_id * 1000 + config$config_id
    )

    cdata <- build_choice_data(sim, eta = eta, n_alts = n_alts)
    est <- estimate_alpha_clogit(cdata)

    tibble(
      rep = rep_id,
      config_id = config$config_id,
      true_alpha = config$true_alpha,
      base_failure_rate = config$base_failure_rate,
      failure_sd = config$failure_sd,
      eta = eta,
      alpha_hat = est$alpha,
      alpha_se = est$se,
      pi_hat = est$pi,
      converged = est$converged,
      n_patients = nrow(sim$chosen),
      n_specs = sim$n_spec
    )
  }, error = function(e) {
    tibble(
      rep = rep_id,
      config_id = config$config_id,
      true_alpha = config$true_alpha,
      base_failure_rate = config$base_failure_rate,
      failure_sd = config$failure_sd,
      eta = eta,
      alpha_hat = NA_real_,
      alpha_se = NA_real_,
      pi_hat = NA_real_,
      converged = FALSE,
      n_patients = NA_integer_,
      n_specs = NA_integer_
    )
  })
}

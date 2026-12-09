## The forward-looking estimator: a conditional logit of the referral on the
## quality belief, familiarity, distance, and the surgeon effects, with the
## continuation value of the quality-learning problem solved by fitted value
## iteration and alpha profiled. Shared by A7_fwd-estimation.R (the data) and
## analysis/simulation/forward-looking/ (the simulation that validates it
## against the exact solution). A dataset is a list sim with n and k (referral
## by alternative counts of the pair's patients and successes), dist, choice
## (the chosen column), J, kappa (one entry per familiarity bin), fam_form,
## rho, eta, beta, n_solve (referrals the problem is solved over, Inf for the
## stationary problem), t_made (referrals made so far), and optionally avail,
## a logical matrix of the alternatives open to each row; NULL means every
## alternative. Unavailable alternatives have zero counts, drop out of every
## log-sum, sum, and order statistic, get utility -Inf in the logit, and get
## no continuation value.

## Familiarity --------------------------------------------------------------

## bins 1, 2, 3, 4, 5, [6,7], [8,10], [11,15], 16+ in the pair's referral count
fam_bin <- function(n) {
  b <- findInterval(n, c(1, 2, 3, 4, 5, 6, 8, 11, 16))
  if (is.matrix(n)) matrix(b, nrow(n)) else b
}
## familiarity enters utility as kappa times a design in the referral count:
## "bins", one indicator per bin above (the paper's form), or "log", a single
## coefficient on log(1 + n), the paper's earlier form
fam_design <- function(n, form = "bins") {
  if (form == "log") return(list(log(1 + n)))
  b <- fam_bin(n)
  lapply(1:9, function(j) (b == j) * 1)
}
fam_term <- function(n, kappa, form = "bins") {
  if (!length(kappa)) return(0 * n)
  if (form == "bins") {
    f <- c(0, kappa)[fam_bin(n) + 1]
    return(if (is.matrix(n)) matrix(f, nrow(n)) else f)
  }
  Reduce(`+`, Map(function(k, X) k * X, kappa, fam_design(n, form)))
}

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
## surgeons of (chosen - probability) times that parameter's regressor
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

## Fitted value iteration ------------------------------------------------------
##
## The value of a state with r referrals to go is the frozen-belief value,
## exact, plus the value of learning, fitted by a network on features of the
## state and on alpha, so that one solve serves every alpha the profile tries.
## With a finite horizon, backward induction runs over referrals to go on a
## sample of observed states, each assigned its own alpha, with each step's
## fit supplying the successor values for the next. With n_solve = Inf the
## problem is stationary (the paper's, beta = 0.95 for ever): one network is
## refit from its own successor values until the fitted learning value stops
## changing.

beliefs <- function(n, k, rho, eta) {
  m <- (rho * eta + k) / (eta + n)
  list(m = m, v = m * (1 - m) / (eta + n + 1))
}

lse_rows <- function(V, avail = NULL) {
  if (!is.null(avail)) V[!avail] <- -Inf
  vmax <- do.call(pmax, as.data.frame(V))
  vmax + log(rowSums(exp(V - vmax)))
}

## what the state is worth if beliefs never changed: the log-sum of alpha
## times the belief means at each of the r referrals left (for ever when r is
## Inf); alpha is one value per row
frozen_value <- function(m, alpha, r, beta, avail = NULL) lse_rows(alpha * m, avail) * (1 - beta^r) / (1 - beta)

## summaries that do not depend on which surgeon holds which belief: the
## top belief means and posterior variances, the counts behind them, their
## sums, the number of untried and of available surgeons, and alpha. An order
## statistic that does not exist (fewer available surgeons than its rank) is 0
state_features <- function(m, n, v, alpha, avail = NULL) {
  J <- ncol(m)
  if (is.null(avail)) avail <- matrix(TRUE, nrow(m), J)
  mo <- m
  mo[!avail] <- -Inf
  vo <- v
  vo[!avail] <- -Inf
  top <- max.col(mo, ties.method = "first")
  finite0 <- function(x) ifelse(is.finite(x), x, 0)
  cbind(alpha = alpha,
        lse = lse_rows(alpha * m, avail),
        untried = rowSums((n == 0) & avail),
        n_avail = rowSums(avail),
        m1 = rowMaxs(mo),
        m2 = finite0(rowOrderStats(mo, which = max(J - 1, 1))),
        m3 = finite0(rowOrderStats(mo, which = max(J - 2, 1))),
        n_top = n[cbind(seq_len(nrow(n)), top)],
        n_max = rowMaxs(n),
        n_mean = rowSums(n) / rowSums(avail),
        v1 = rowMaxs(vo),
        v2 = finite0(rowOrderStats(vo, which = max(J - 1, 1))),
        v_sum = rowSums(v * avail),
        v_sq = rowSums(v^2 * avail),
        m_sum = rowSums(m * avail),
        m_sq = rowSums(m^2 * avail),
        mv = rowSums(m * v * avail))
}

## single hidden layer on standardized features; constant features dropped;
## Wts warm-starts the weights from an earlier fit on the same features
fit_net <- function(X, y, size = 16, decay = 1e-3, maxit = 200, Wts = NULL) {
  keep <- colSds(X) > 0
  X <- X[, keep, drop = FALSE]
  mu <- colMeans(X)
  s <- colSds(X)
  y_mu <- mean(y)
  y_s <- max(sd(y), 1e-8)
  net <- if (is.null(Wts)) {
    nnet(scale(X, mu, s), (y - y_mu) / y_s, size = size, linout = TRUE, decay = decay, maxit = maxit, trace = FALSE, MaxNWts = 10000)
  } else {
    nnet(scale(X, mu, s), (y - y_mu) / y_s, size = size, linout = TRUE, decay = decay, maxit = maxit, trace = FALSE, MaxNWts = 10000, Wts = Wts)
  }
  list(net = net, keep = keep, mu = mu, s = s, y_mu = y_mu, y_s = y_s,
       rmse = sqrt(mean((as.vector(predict(net, scale(X, mu, s))) * y_s + y_mu - y)^2)), sd_y = sd(y))
}

## the learning part of the value; zero before any fit exists
predict_net <- function(fit, X) {
  if (is.null(fit)) return(rep(0, nrow(X)))
  as.vector(predict(fit$net, scale(X[, fit$keep, drop = FALSE], fit$mu, fit$s))) * fit$y_s + fit$y_mu
}

## expected value at each available surgeon's successor state, success or
## failure weighted by the belief, with r referrals to go after the referral:
## the frozen part plus the fitted learning part, or zero when r is 0. All
## successors of all rows are stacked into one matrix per outcome
successor_ev <- function(n, k, alpha, rho, eta, beta, r, fit, avail = NULL) {
  N <- nrow(n)
  J <- ncol(n)
  m <- beliefs(n, k, rho, eta)$m
  if (r == 0) return(matrix(0, N, J))
  rows <- rep(seq_len(N), times = J)
  cols <- rep(seq_len(J), each = N)
  if (!is.null(avail)) {
    keep <- avail[cbind(rows, cols)]
    rows <- rows[keep]
    cols <- cols[keep]
  }
  at <- cbind(seq_along(rows), cols)
  n1 <- n[rows, , drop = FALSE]
  n1[at] <- n1[at] + 1L
  k1 <- k[rows, , drop = FALSE]
  a <- alpha[rows]
  av <- if (is.null(avail)) NULL else avail[rows, , drop = FALSE]
  value <- function(nn, kk) {
    b <- beliefs(nn, kk, rho, eta)
    frozen_value(b$m, a, r, beta, av) + predict_net(fit, state_features(b$m, nn, b$v, a, av))
  }
  Vf <- value(n1, k1)
  k1[at] <- k1[at] + 1L
  Vs <- value(n1, k1)
  ev <- matrix(NA_real_, N, J)
  ev[cbind(rows, cols)] <- m[cbind(rows, cols)] * Vs + (1 - m[cbind(rows, cols)]) * Vf
  ev
}

## on the training states, each with its own alpha spread over the range the
## profile will search. Finite horizon: backward induction, fits[[r]]
## predicting the learning part with r referrals to go. Stationary (n_solve
## Inf): one fit, refit from its own successor values, warm-started, until the
## learning values change by less than tol of their spread or max_iter passes;
## the training set then also holds one successor of each state (a random
## available alternative and outcome), so the network is fit where the
## recursion evaluates it, which keeps the iteration from drifting. rmse and
## sd_L record each fit
solve_fitted <- function(n, k, alpha_range, rho, eta, beta, n_solve, size = 16, avail = NULL, tol = 0.02, max_iter = 150, cells = 2e7) {
  N <- nrow(n)
  ## successor values in batches of rows, as in fitted_ev
  successor_batched <- function(r, fit) {
    ev <- matrix(NA_real_, nrow(n), ncol(n))
    for (chunk in split(seq_len(nrow(n)), ceiling(seq_len(nrow(n)) / max(1, floor(cells / ncol(n)^2))))) {
      ev[chunk, ] <- successor_ev(n[chunk, , drop = FALSE], k[chunk, , drop = FALSE], alpha[chunk], rho, eta, beta, r, fit,
                                  if (is.null(avail)) NULL else avail[chunk, , drop = FALSE])
    }
    ev
  }
  alpha <- alpha_range[1] + diff(alpha_range) * ((seq_len(N) * (sqrt(5) - 1) / 2) %% 1)
  if (is.infinite(n_solve)) {
    open <- if (is.null(avail)) matrix(TRUE, N, ncol(n)) else avail
    at <- cbind(seq_len(N), max.col(matrix(runif(N * ncol(n)), N) * open, ties.method = "first"))
    n1 <- n
    n1[at] <- n1[at] + 1
    k1 <- k
    k1[at] <- k1[at] + rbinom(N, 1, beliefs(n, k, rho, eta)$m[at])
    n <- rbind(n, n1)
    k <- rbind(k, k1)
    alpha <- c(alpha, alpha)
    if (!is.null(avail)) avail <- rbind(avail, avail)
  }
  b <- beliefs(n, k, rho, eta)
  X <- state_features(b$m, n, b$v, alpha, avail)
  if (is.finite(n_solve)) {
    fits <- vector("list", n_solve)
    for (r in seq_len(n_solve)) {
      ev <- successor_batched(r - 1, if (r > 1) fits[[r - 1]] else NULL)
      L <- lse_rows(alpha * b$m + beta * ev, avail) - frozen_value(b$m, alpha, r, beta, avail)
      fits[[r]] <- fit_net(X, L, size = size)
    }
    iterations <- n_solve
    change <- NA_real_
  } else {
    fit <- NULL
    L_old <- 0
    for (iterations in seq_len(max_iter)) {
      ev <- successor_batched(Inf, fit)
      L <- lse_rows(alpha * b$m + beta * ev, avail) - frozen_value(b$m, alpha, Inf, beta, avail)
      fit <- fit_net(X, L, size = size, Wts = if (is.null(fit)) NULL else fit$net$wts)
      change <- max(abs(L - L_old)) / max(sd(L), 1e-8)
      L_old <- L
      if (change < tol) break
    }
    fits <- list(fit)
  }
  list(fits = fits, rho = rho, eta = eta, beta = beta, n_solve = n_solve, iterations = iterations, change = change,
       converged = if (is.finite(n_solve)) NA else change < tol,
       rmse = sapply(fits, `[[`, "rmse"), sd_L = sapply(fits, `[[`, "sd_y"))
}

## continuation value of each surgeon at each row at one alpha, by the row's
## referrals to go (all rows at once when the problem is stationary), in
## batches of rows so that each stacked successor matrix (rows x J by J)
## holds at most `cells` entries
fitted_ev <- function(sol, n, k, t_made, alpha, avail = NULL, cells = 2e7) {
  batch <- max(1, floor(cells / ncol(n)^2))
  R <- if (is.finite(sol$n_solve)) sol$n_solve - t_made - 1 else rep(Inf, nrow(n))
  ev <- matrix(NA_real_, nrow(n), ncol(n))
  for (r in unique(R)) {
    rows <- which(R == r)
    fit <- if (is.finite(r)) { if (r > 0) sol$fits[[r]] else NULL } else sol$fits[[1]]
    for (chunk in split(rows, ceiling(seq_along(rows) / batch))) {
      ev[chunk, ] <- successor_ev(n[chunk, , drop = FALSE], k[chunk, , drop = FALSE], rep(alpha, length(chunk)), sol$rho, sol$eta,
                                  sol$beta, r, fit, if (is.null(avail)) NULL else avail[chunk, , drop = FALSE])
    }
  }
  ev
}

## Estimator -----------------------------------------------------------------

## one solve over the profile's alpha range on an evenly spaced sample of the
## dataset's own rows, then the profile evaluates it at each alpha
fit_fitted <- function(sim, alpha_grid, start, size = 16, n_train = 2000) {
  rows <- round(seq(1, nrow(sim$n), length.out = min(n_train, nrow(sim$n))))
  sol <- solve_fitted(sim$n[rows, , drop = FALSE], sim$k[rows, , drop = FALSE], range(alpha_grid),
                      sim$rho, sim$eta, sim$beta, sim$n_solve, size, if (is.null(sim$avail)) NULL else sim$avail[rows, , drop = FALSE])
  fit <- profile_alpha(sim, alpha_grid, start, function(alpha) lapply(alpha, function(a) fitted_ev(sol, sim$n, sim$k, sim$t_made, a, sim$avail)))
  fit$sol <- sol
  fit
}

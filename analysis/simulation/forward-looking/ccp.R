## CCP forward-simulation estimator (Hotz, Miller, Sanders, and Smith). The continuation value of each successor
## state is the expected discounted sum of flow utility plus the logit term (Euler's constant minus the log choice
## probability) along future referral paths drawn from choice probabilities, with outcomes drawn from the PCP's
## beliefs. Flow utility is linear in alpha, the familiarity bins, distance, and the surgeon effects, so the
## continuation is too, and the second stage is a conditional logit on constructed regressors. The first stage is
## a flexible logit of choices on the state; prob_oracle uses the exact solution instead, as a code check.
## Familiarity: 16+ shares the 11-15 coefficient (the simulated data never reach 16).

ccp_gamma <- 0.5772156649

## familiarity dummies with 11-15 and 16+ merged
fam_merged <- function(n) {
  d <- fam_design(n, "bins")
  c(d[1:7], list(d[[8]] + d[[9]]))
}

## conditional logit linear in parameters: X is a list of referrals-by-alternatives regressors
fit_lin_clogit <- function(X, choice, offset = 0, start = NULL) {
  N <- nrow(X[[1]])
  Y <- matrix(0, N, ncol(X[[1]]))
  Y[cbind(seq_len(N), choice)] <- 1
  util <- function(th) Reduce(`+`, Map(`*`, th, X)) + offset
  f <- function(th) -clogit_ll(util(th), choice)
  g <- function(th) {
    R <- Y - row_softmax(util(th))
    -sapply(X, function(x) sum(R * x))
  }
  if (is.null(start)) start <- rep(0, length(X))
  opt <- optim(start, f, g, method = "BFGS", control = list(maxit = 1000))
  list(theta = opt$par, ll = -opt$value, converged = opt$convergence == 0)
}

## first-stage regressors: beliefs, their interactions with referrals made, standing against the best
## alternative, distance, familiarity, and surgeon dummies
first_features <- function(n, k, dist, rho, eta) {
  b <- beliefs(n, k, rho, eta)
  t <- rowSums(n)
  J <- ncol(n)
  c(list(b$m, b$m^2, b$v, b$m * b$v, b$m - rowMaxs(b$m), t * b$m, t * b$v, dist),
    fam_merged(n),
    lapply(2:J, function(l) matrix(rep(seq_len(J) == l, each = nrow(n)) * 1, nrow(n))))
}

prob_first <- function(sim) {
  fs <- fit_lin_clogit(first_features(sim$n, sim$k, sim$dist, sim$rho, sim$eta), sim$choice)
  function(n, k, dist, origin) row_softmax(Reduce(`+`, Map(`*`, fs$theta, first_features(n, k, dist, sim$rho, sim$eta))))
}

## exact choice probabilities at any state, from the solution that generated the data
prob_oracle <- function(sim) {
  xi <- matrix(sim$xi, 1)
  function(n, k, dist, origin) {
    ty <- sim$type[origin]
    P <- matrix(NA_real_, nrow(n), ncol(n))
    for (tau in unique(ty)) {
      r <- which(ty == tau)
      nr <- n[r, , drop = FALSE]
      kr <- k[r, , drop = FALSE]
      ev <- matrix(dp_ev(sim$sols[[tau]], nr, kr)[, , 1], length(r))
      U <- sim$alpha * beliefs(nr, kr, sim$rho, sim$eta)$m + fam_term(nr, sim$kappa, sim$fam_form) + sim$pi * dist[r, , drop = FALSE] +
        xi[rep(1, length(r)), , drop = FALSE] + sim$beta * ev
      P[r, ] <- row_softmax(U)
    }
    P
  }
}

## discounted sums along simulated paths from each start state, averaged over draws: A beliefs of the chosen
## surgeon, B familiarity bins, C distance, D surgeon chosen, E the logit term. steps is the referrals left
## in the horizon; origin is the data row each start state comes from
ccp_paths <- function(n, k, dist, steps, origin, prob, rho, eta, beta, draws = 50, chunk = 2e5) {
  M <- nrow(n)
  J <- ncol(n)
  out <- list(A = numeric(M), B = matrix(0, M, 8), C = numeric(M), D = matrix(0, M, J), E = numeric(M))
  for (ch in split(seq_len(M), ceiling(seq_len(M) / max(1, floor(chunk / draws))))) {
    idx <- rep(ch, each = draws)
    nn <- n[idx, , drop = FALSE]
    kk <- k[idx, , drop = FALSE]
    dd <- dist[idx, , drop = FALSE]
    st <- steps[idx]
    np <- length(idx)
    A <- numeric(np)
    B <- matrix(0, np, 8)
    C <- numeric(np)
    D <- matrix(0, np, J)
    E <- numeric(np)
    for (tau in seq_len(max(st, 0)) - 1) {
      act <- which(st > tau)
      nA <- nn[act, , drop = FALSE]
      kA <- kk[act, , drop = FALSE]
      P <- prob(nA, kA, dd[act, , drop = FALSE], origin[idx[act]])
      j <- max.col(runif(length(act)) < rowCumsums(P), ties.method = "first")
      at <- cbind(seq_along(act), j)
      m <- beliefs(nA, kA, rho, eta)$m[at]
      w <- beta^tau
      A[act] <- A[act] + w * m
      bin <- pmin(fam_bin(nA[at]), 8)
      hit <- bin > 0
      B[cbind(act[hit], bin[hit])] <- B[cbind(act[hit], bin[hit])] + w
      C[act] <- C[act] + w * dd[act, , drop = FALSE][at]
      D[cbind(act, j)] <- D[cbind(act, j)] + w
      E[act] <- E[act] + w * (ccp_gamma - log(P[at]))
      kk[cbind(act, j)] <- kk[cbind(act, j)] + rbinom(length(act), 1, m)
      nn[cbind(act, j)] <- nn[cbind(act, j)] + 1L
    }
    g <- rep(seq_along(ch), each = draws)
    out$A[ch] <- rowsum(A, g)[, 1] / draws
    out$B[ch, ] <- rowsum(B, g) / draws
    out$C[ch] <- rowsum(C, g)[, 1] / draws
    out$D[ch, ] <- rowsum(D, g) / draws
    out$E[ch] <- rowsum(E, g)[, 1] / draws
  }
  out
}

## second stage: current flow regressors plus beta times the expected continuation regressors over the
## success and failure successors of each choice
fit_ccp <- function(sim, prob, draws = 50) {
  N <- nrow(sim$n)
  J <- sim$J
  m <- belief_mean(sim)
  rows <- rep(seq_len(N), times = J)
  cols <- rep(seq_len(J), each = N)
  at <- cbind(seq_along(rows), cols)
  n1 <- sim$n[rows, , drop = FALSE]
  n1[at] <- n1[at] + 1L
  kf <- sim$k[rows, , drop = FALSE]
  ks <- kf
  ks[at] <- ks[at] + 1L
  steps <- sim$n_solve - sim$t_made[rows] - 1
  S <- ccp_paths(rbind(n1, n1), rbind(ks, kf), sim$dist[c(rows, rows), , drop = FALSE], c(steps, steps), c(rows, rows),
                 prob, sim$rho, sim$eta, sim$beta, draws)
  NJ <- N * J
  mj <- m[cbind(rows, cols)]
  mix <- function(x) matrix(mj * x[seq_len(NJ)] + (1 - mj) * x[NJ + seq_len(NJ)], N, J)
  b <- sim$beta
  X <- c(list(m + b * mix(S$A)),
         Map(function(f, l) f + b * mix(S$B[, l]), fam_merged(sim$n), 1:8),
         list(sim$dist + b * mix(S$C)),
         lapply(2:J, function(l) matrix(rep(seq_len(J) == l, each = N) * 1, N) + b * mix(S$D[, l])))
  fit <- fit_lin_clogit(X, sim$choice, offset = b * mix(S$E))
  th <- fit$theta
  list(alpha = th[1], kappa = c(th[2:9], th[9]), pi = th[10], xi = th[11:(9 + J)], ll = fit$ll, converged = fit$converged)
}

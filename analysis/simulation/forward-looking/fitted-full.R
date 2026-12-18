## Fitted-DP estimator with the full utility in the continuation value. The network is trained over alpha at one
## set of static parameters (familiarity, distance, surgeon effects). The estimator solves at the current
## estimates, profiles alpha with the continuation as an offset, re-solves at the new estimates, and repeats until
## the static parameters settle. Uses the helpers in analysis/vrdc/_programs.R.

discount_sum <- function(r, beta) if (is.infinite(r)) 1 / (1 - beta) else (1 - beta^r) / (1 - beta)

## static utility at the base parameters (base$xi includes the reference 0)
static_full <- function(n, dist, base, fam_form) {
  fam_term(n, base$kappa, fam_form) + base$pi * dist + matrix(base$xi, nrow(n), ncol(n), byrow = TRUE)
}

## surgeon-order-free summaries of the state under the full utility U
features_full <- function(U, m, v, n, dfam, alpha, avail = NULL) {
  J <- ncol(U)
  if (is.null(avail)) avail <- matrix(TRUE, nrow(U), J)
  Uo <- U
  Uo[!avail] <- -Inf
  l <- lse_rows(U, avail)
  P <- exp(Uo - l)
  finite0 <- function(x) ifelse(is.finite(x), x, 0)
  cbind(alpha = alpha, lse = l,
        u1 = rowMaxs(Uo) - l,
        u2 = finite0(rowOrderStats(Uo, which = max(J - 1, 1)) - l),
        u3 = finite0(rowOrderStats(Uo, which = max(J - 2, 1)) - l),
        entropy = -rowSums(ifelse(P > 0, P * log(P), 0)),
        pm = rowSums(P * m), pv = rowSums(P * v), apv = alpha * rowSums(P * v), pv_sq = rowSums(P * v^2),
        pn = rowSums(P * n), p_untried = rowSums(P * (n == 0)), pdfam = rowSums(P * dfam),
        untried = rowSums((n == 0) & avail), n_avail = rowSums(avail),
        v1 = rowMaxs(ifelse(avail, v, -Inf)), v_sum = rowSums(v * avail))
}

## value of a state: current information exactly plus fitted new information, with r referrals to go
state_value <- function(n, k, dist, a, base, rho, eta, beta, r, fit, fam_form, avail = NULL) {
  b <- beliefs(n, k, rho, eta)
  U <- a * b$m + static_full(n, dist, base, fam_form)
  dfam <- fam_term(n + 1L, base$kappa, fam_form) - fam_term(n, base$kappa, fam_form)
  lse_rows(U, avail) * discount_sum(r, beta) + predict_net(fit, features_full(U, b$m, b$v, n, dfam, a, avail))
}

## expected continuation value of each available surgeon
successor_ev_full <- function(n, k, dist, a, base, rho, eta, beta, r, fit, fam_form, avail = NULL) {
  N <- nrow(n)
  J <- ncol(n)
  if (r == 0) return(matrix(0, N, J))
  m <- beliefs(n, k, rho, eta)$m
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
  av <- if (is.null(avail)) NULL else avail[rows, , drop = FALSE]
  value <- function(kk) state_value(n1, kk, dist[rows, , drop = FALSE], a[rows], base, rho, eta, beta, r, fit, fam_form, av)
  Vf <- value(k1)
  k1[at] <- k1[at] + 1L
  Vs <- value(k1)
  mj <- m[cbind(rows, cols)]
  ev <- matrix(NA_real_, N, J)
  ev[cbind(rows, cols)] <- mj * Vs + (1 - mj) * Vf
  ev
}

## solve over alpha at the base parameters: backward induction (finite) or iterate (n_solve = Inf); init is a
## previous solve whose network weights start each fit
solve_fitted_full <- function(n, k, dist, alpha_range, base, rho, eta, beta, n_solve, fam_form = "bins", size = 16,
                              avail = NULL, tol = 0.02, max_iter = 150, cells = 2e7, init = NULL) {
  warm <- function(r) if (is.null(init)) NULL else init$fits[[min(r, length(init$fits))]]$net$wts
  fit_warm <- function(X, y, Wts) tryCatch(fit_net(X, y, size = size, Wts = Wts), error = function(e) fit_net(X, y, size = size))
  N <- nrow(n)
  a <- alpha_range[1] + diff(alpha_range) * ((seq_len(N) * (sqrt(5) - 1) / 2) %% 1)
  ## stationary: add one random successor per row so training covers states one referral on
  if (is.infinite(n_solve)) {
    open <- if (is.null(avail)) matrix(TRUE, N, ncol(n)) else avail
    at <- cbind(seq_len(N), max.col(matrix(runif(N * ncol(n)), N) * open, ties.method = "first"))
    n1 <- n
    n1[at] <- n1[at] + 1
    k1 <- k
    k1[at] <- k1[at] + rbinom(N, 1, beliefs(n, k, rho, eta)$m[at])
    n <- rbind(n, n1)
    k <- rbind(k, k1)
    dist <- rbind(dist, dist)
    a <- c(a, a)
    if (!is.null(avail)) avail <- rbind(avail, avail)
  }
  batched <- function(r, fit) {
    ev <- matrix(NA_real_, nrow(n), ncol(n))
    for (ch in split(seq_len(nrow(n)), ceiling(seq_len(nrow(n)) / max(1, floor(cells / ncol(n)^2))))) {
      ev[ch, ] <- successor_ev_full(n[ch, , drop = FALSE], k[ch, , drop = FALSE], dist[ch, , drop = FALSE], a[ch],
                                    base, rho, eta, beta, r, fit, fam_form, if (is.null(avail)) NULL else avail[ch, , drop = FALSE])
    }
    ev
  }
  b <- beliefs(n, k, rho, eta)
  U <- a * b$m + static_full(n, dist, base, fam_form)
  dfam <- fam_term(n + 1L, base$kappa, fam_form) - fam_term(n, base$kappa, fam_form)
  X <- features_full(U, b$m, b$v, n, dfam, a, avail)
  if (is.finite(n_solve)) {
    fits <- vector("list", n_solve)
    for (r in seq_len(n_solve)) {
      L <- lse_rows(U + beta * batched(r - 1, if (r > 1) fits[[r - 1]] else NULL), avail) - lse_rows(U, avail) * discount_sum(r, beta)
      fits[[r]] <- fit_warm(X, L, warm(r))
    }
    iterations <- n_solve
    change <- NA_real_
  } else {
    W <- lse_rows(U, avail) * discount_sum(Inf, beta)
    fit <- if (is.null(init)) NULL else init$fits[[1]]
    L_old <- 0
    for (iterations in seq_len(max_iter)) {
      L <- lse_rows(U + beta * batched(Inf, fit), avail) - W
      fit <- fit_warm(X, L, if (is.null(fit)) NULL else fit$net$wts)
      change <- max(abs(L - L_old)) / max(sd(L), 1e-8)
      L_old <- L
      if (change < tol) break
    }
    fits <- list(fit)
  }
  list(fits = fits, base = base, rho = rho, eta = eta, beta = beta, n_solve = n_solve, fam_form = fam_form,
       iterations = iterations, change = change, converged = if (is.finite(n_solve)) NA else change < tol,
       rmse = sapply(fits, `[[`, "rmse"), sd_L = sapply(fits, `[[`, "sd_y"))
}

## continuation values at one alpha and the solve's static parameters, in batches
fitted_ev_full <- function(sol, n, k, dist, t_made, alpha, avail = NULL, cells = 2e7) {
  a <- rep(alpha, nrow(n))
  batch <- max(1, floor(cells / ncol(n)^2))
  R <- if (is.finite(sol$n_solve)) sol$n_solve - t_made - 1 else rep(Inf, nrow(n))
  ev <- matrix(NA_real_, nrow(n), ncol(n))
  for (r in unique(R)) {
    rows <- which(R == r)
    fit <- if (is.finite(r)) { if (r > 0) sol$fits[[r]] else NULL } else sol$fits[[1]]
    for (ch in split(rows, ceiling(seq_along(rows) / batch))) {
      ev[ch, ] <- successor_ev_full(n[ch, , drop = FALSE], k[ch, , drop = FALSE], dist[ch, , drop = FALSE], a[ch],
                                    sol$base, sol$rho, sol$eta, sol$beta, r, fit, sol$fam_form, if (is.null(avail)) NULL else avail[ch, , drop = FALSE])
    }
  }
  ev
}

## solve at the current static parameters, profile alpha with the continuation as an offset, and move to the
## fixed point of that map by Anderson acceleration over the last few passes (plain iteration cycles).
## Familiarity bins above the highest in the data share its coefficient.
fit_fitted_full <- function(sim, alpha_grid, start, size = 16, n_train = 2000, max_pass = 12, tol = 0.05, memory = 4) {
  rows <- round(seq(1, nrow(sim$n), length.out = min(n_train, nrow(sim$n))))
  nb <- length(sim$kappa)
  present <- which(seq_len(nb) %in% fam_bin(sim$n))
  top <- max(present)
  pack <- function(th) c(th$kappa[present], th$pi, th$xi)
  unpack <- function(p) {
    kappa <- replace(start$kappa, present, p[seq_along(present)])
    kappa[seq_len(nb) > top] <- kappa[top]
    list(kappa = kappa, pi = p[length(present) + 1], xi = p[-seq_len(length(present) + 1)])
  }
  x <- pack(start)
  X_in <- G_out <- sol <- NULL
  changes <- numeric(0)
  for (pass in seq_len(max_pass)) {
    theta <- unpack(x)
    sol <- solve_fitted_full(sim$n[rows, , drop = FALSE], sim$k[rows, , drop = FALSE], sim$dist[rows, , drop = FALSE], range(alpha_grid),
                             list(kappa = theta$kappa, pi = theta$pi, xi = c(0, theta$xi)), sim$rho, sim$eta, sim$beta, sim$n_solve,
                             sim$fam_form, size, if (is.null(sim$avail)) NULL else sim$avail[rows, , drop = FALSE], init = sol)
    fit <- profile_alpha(sim, alpha_grid, theta, function(alpha) lapply(alpha, function(a) fitted_ev_full(sol, sim$n, sim$k, sim$dist, sim$t_made, a, sim$avail)))
    g <- pack(fit)
    changes[pass] <- max(abs(g - x))
    if (changes[pass] < tol) break
    X_in <- cbind(X_in, x)[, max(1, ncol(cbind(X_in, x)) - memory):ncol(cbind(X_in, x)), drop = FALSE]
    G_out <- cbind(G_out, g)[, max(1, ncol(cbind(G_out, g)) - memory):ncol(cbind(G_out, g)), drop = FALSE]
    x <- g
    if (ncol(X_in) > 1) {
      R <- G_out - X_in
      dR <- R[, -1, drop = FALSE] - R[, -ncol(R), drop = FALSE]
      dG <- G_out[, -1, drop = FALSE] - G_out[, -ncol(G_out), drop = FALSE]
      gamma <- tryCatch(qr.solve(dR, R[, ncol(R)]), error = function(e) NULL)
      if (!is.null(gamma) && all(is.finite(gamma))) x <- g - as.vector(dG %*% gamma)
    }
  }
  fit$kappa <- unpack(g)$kappa
  c(fit, list(passes = pass, converged = changes[pass] < tol, changes = changes, sol = sol))
}

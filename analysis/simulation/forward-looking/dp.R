## Exact solution of the PCP's dynamic problem. A state is the vector of codes
## n*(n_t+2)+k across surgeons; surgeons are interchangeable within a block,
## so codes are sorted within each block, and a class is one (block, code) in
## a state. Every surgeon in its own block is the fully heterogeneous case.

## familiarity bins 1, 2, 3, 4, 5, [6,7], [8,10], [11,15], 16+
fam_bin <- function(n) {
  b <- findInterval(n, c(1, 2, 3, 4, 5, 6, 8, 11, 16))
  if (is.matrix(n)) matrix(b, nrow(n)) else b
}
## familiarity enters utility as kappa times a design in the referral count:
## "bins", one indicator per bin above (the paper's form), or "log", a single
## coefficient on log(1 + n), the paper's earlier form, which leaves the
## exploration benefit's shape in n unabsorbed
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

sort_rows <- function(X) {
  M <- nrow(X)
  o <- order(rep(seq_len(M), ncol(X)), as.vector(X))
  matrix(as.vector(X)[o], M, ncol(X), byrow = TRUE)
}

sort_blocks <- function(X, blocks) {
  for (cc in blocks) if (length(cc) > 1) X[, cc] <- sort_rows(X[, cc, drop = FALSE])
  X
}

state_key <- function(X) do.call(paste, c(as.data.frame(X), sep = ","))

enumerate_states <- function(n_t, blocks) {
  J <- sum(lengths(blocks))
  base <- n_t + 2
  n_blocks <- length(blocks)
  block_of <- integer(J)
  for (b in seq_along(blocks)) block_of[blocks[[b]]] <- b
  layers <- vector("list", n_t + 1)
  classes <- vector("list", n_t)
  S <- matrix(0L, 1, J)
  layers[[1]] <- list(states = S, key = state_key(S))
  for (t in seq_len(n_t)) {
    S <- layers[[t]]$states
    long <- tibble(state = rep(seq_len(nrow(S)), each = J), block = rep(block_of, nrow(S)),
                   code = as.vector(t(S))) %>%
      count(state, block, code, name = "mult")
    X <- S[long$state, , drop = FALSE]
    col <- max.col((X == long$code) & outer(long$block, block_of, "=="), ties.method = "first")
    pos <- cbind(seq_len(nrow(X)), col)
    n <- long$code %/% base
    k <- long$code %% base
    Xs <- X
    Xs[pos] <- (n + 1L) * base + k + 1L
    Xf <- X
    Xf[pos] <- (n + 1L) * base + k
    ks <- state_key(sort_blocks(Xs, blocks))
    kf <- state_key(sort_blocks(Xf, blocks))
    nxt_key <- unique(c(ks, kf))
    nxt <- sort_blocks(rbind(Xs, Xf), blocks)[match(nxt_key, c(ks, kf)), , drop = FALSE]
    layers[[t + 1]] <- list(states = nxt, key = nxt_key)
    classes[[t]] <- tibble(state = long$state, block = long$block, code = long$code, mult = long$mult,
                           id = (long$state - 1) * n_blocks * base^2 + (long$block - 1) * base^2 + long$code,
                           succ_s = match(ks, nxt_key), succ_f = match(kf, nxt_key))
  }
  list(J = J, n_t = n_t, blocks = blocks, block_of = block_of, n_blocks = n_blocks,
       layers = layers, classes = classes)
}

## V[[t]] is the value at each state of layer t, one column per alpha. The
## problem is learning about quality with logit shocks and nothing else:
## familiarity, distance, and fixed effects are flow utility in the choice and
## do not enter the continuation value, so surgeons are interchangeable here
## and the enumeration is one block
solve_dp <- function(enum, alpha, rho, eta, beta) {
  base <- enum$n_t + 2
  V <- vector("list", enum$n_t + 1)
  V[[enum$n_t + 1]] <- matrix(0, nrow(enum$layers[[enum$n_t + 1]]$states), length(alpha))
  for (t in enum$n_t:1) {
    cl <- enum$classes[[t]]
    n <- cl$code %/% base
    m <- (rho * eta + cl$code %% base) / (eta + n)
    EV <- m * V[[t + 1]][cl$succ_s, , drop = FALSE] + (1 - m) * V[[t + 1]][cl$succ_f, , drop = FALSE]
    v <- outer(m, alpha) + beta * EV
    ## log-sum-exp shifted by each state's own maximum so no state underflows
    smax <- v[match(seq_len(nrow(enum$layers[[t]]$states)), cl$state), , drop = FALSE]
    pos <- sequence(rle(cl$state)$lengths)
    for (p in seq_len(max(pos))[-1]) {
      idx <- which(pos == p)
      smax[cl$state[idx], ] <- pmax(smax[cl$state[idx], , drop = FALSE], v[idx, , drop = FALSE])
    }
    V[[t]] <- log(rowsum(cl$mult * exp(v - smax[cl$state, , drop = FALSE]), cl$state)) + smax
  }
  list(enum = enum, alpha = alpha, rho = rho, eta = eta, beta = beta, V = V)
}

## expected continuation value of each surgeon at each row's state, rows by surgeons by alpha
dp_ev <- function(sol, n_mat, k_mat) {
  enum <- sol$enum
  base <- enum$n_t + 2
  codes <- ifelse(n_mat > 0, n_mat * base + k_mat, 0L)
  t <- rowSums(n_mat)
  out <- array(NA_real_, c(nrow(n_mat), ncol(n_mat), length(sol$alpha)))
  for (tt in unique(t)) {
    rows <- which(t == tt)
    cl <- enum$classes[[tt + 1]]
    V1 <- sol$V[[tt + 2]]
    state <- match(state_key(sort_blocks(codes[rows, , drop = FALSE], enum$blocks)), enum$layers[[tt + 1]]$key)
    for (j in seq_len(ncol(n_mat))) {
      r <- match((state - 1) * enum$n_blocks * base^2 + (enum$block_of[j] - 1) * base^2 + codes[rows, j], cl$id)
      m <- (sol$rho * sol$eta + cl$code[r] %% base) / (sol$eta + cl$code[r] %/% base)
      out[rows, j, ] <- m * V1[cl$succ_s[r], , drop = FALSE] + (1 - m) * V1[cl$succ_f[r], , drop = FALSE]
    }
  }
  out
}

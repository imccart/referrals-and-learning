## Summaries and figures from the Monte Carlo results: bias in alpha by
## configuration, the bias surface over alpha and the base failure rate, and
## relative bias by alpha for each failure rate

raw <- read_csv("analysis/simulation/alpha-recovery/results-raw.csv", show_col_types = FALSE)

summary_stats <- raw %>%
  filter(converged) %>%
  group_by(config_id, true_alpha, base_failure_rate, failure_sd, eta) %>%
  summarize(
    n_reps = n(),
    mean_alpha = mean(alpha_hat, na.rm = TRUE),
    median_alpha = median(alpha_hat, na.rm = TRUE),
    bias = mean(alpha_hat - true_alpha, na.rm = TRUE),
    rel_bias = mean((alpha_hat - true_alpha) / true_alpha, na.rm = TRUE),
    rmse = sqrt(mean((alpha_hat - true_alpha)^2, na.rm = TRUE)),
    sd_hat = sd(alpha_hat, na.rm = TRUE),
    mean_se = mean(alpha_se, na.rm = TRUE),
    coverage_95 = mean(abs(alpha_hat - true_alpha) <= 1.96 * alpha_se, na.rm = TRUE),
    reject_null = mean(alpha_hat / alpha_se > 1.96, na.rm = TRUE),
    .groups = "drop"
  )


## ============================================================
## Figure 1: 3D bias surface
## x = true alpha, y = base failure rate, z = bias
## Fixed at quality dispersion SD = 0.03
## ============================================================

surf_dat <- summary_stats %>%
  filter(failure_sd == 0.03) %>%
  select(true_alpha, base_failure_rate, bias)

if (nrow(surf_dat) > 0) {
  ## Polynomial surface fit to smooth out simulation noise
  poly_fit <- lm(bias ~ poly(true_alpha, 3) * base_failure_rate, data = surf_dat)

  fine_alpha <- seq(min(surf_dat$true_alpha), max(surf_dat$true_alpha), length.out = 50)
  fine_fail <- seq(min(surf_dat$base_failure_rate), max(surf_dat$base_failure_rate), length.out = 50)
  pred_grid <- expand.grid(true_alpha = fine_alpha, base_failure_rate = fine_fail)
  pred_grid$bias_hat <- predict(poly_fit, newdata = pred_grid)

  smooth_mat <- matrix(pred_grid$bias_hat, nrow = length(fine_alpha), ncol = length(fine_fail))

  ## Grayscale color ramp (dark = high bias, light = low/negative bias)
  n_colors <- 100
  color_ramp <- colorRampPalette(c("gray95", "gray40"))(n_colors)
  bias_range <- range(smooth_mat, na.rm = TRUE)
  facet_avg <- (smooth_mat[-nrow(smooth_mat), -ncol(smooth_mat)] +
                smooth_mat[-nrow(smooth_mat), -1] +
                smooth_mat[-1, -ncol(smooth_mat)] +
                smooth_mat[-1, -1]) / 4
  color_idx <- round((facet_avg - bias_range[1]) / diff(bias_range) * (n_colors - 1)) + 1
  color_idx <- pmin(pmax(color_idx, 1), n_colors)

  png("results/figures/simulation/fig-bias-surface.png", width = 2000, height = 1600, res = 200)
  par(mar = c(1, 3, 1, 1), family = "sans")
  persp(
    x = fine_alpha, y = fine_fail, z = smooth_mat,
    theta = 40, phi = 22, expand = 0.5,
    col = color_ramp[color_idx],
    xlab = "\nTrue alpha", ylab = "\nBase failure rate", zlab = "",
    main = "",
    ticktype = "detailed", nticks = 5,
    shade = 0.35, border = NA,
    ltheta = 60, lphi = 30
  )
  mtext("Bias", side = 2, line = 1, cex = 1.1)
  dev.off()
}


## ============================================================
## Figure 2: Relative bias vs true alpha by failure rate
## Shows where estimator is "trustworthy" (< 10% relative bias)
## ============================================================

relbias_dat <- summary_stats %>%
  filter(failure_sd == 0.03) %>%
  mutate(
    rel_bias_pct = rel_bias * 100,
    fail_label = paste0("Failure rate = ", base_failure_rate)
  )

if (nrow(relbias_dat) > 0) {
  ## Truncate y-axis so the +/-10% zone is visible; mark clipped points
  y_max <- 150
  plot_dat <- relbias_dat %>%
    mutate(
      clipped = rel_bias_pct > y_max,
      rel_bias_plot = pmin(rel_bias_pct, y_max)
    )

  p2 <- plot_dat %>%
    ggplot(aes(x = true_alpha, y = rel_bias_plot,
               linetype = fail_label, shape = fail_label)) +
    ## Acceptable zone shading
    annotate("rect", xmin = -Inf, xmax = Inf, ymin = -10, ymax = 10,
             fill = "gray90", alpha = 0.5) +
    geom_hline(yintercept = 0, linetype = "solid", color = "gray50") +
    geom_hline(yintercept = c(-10, 10), linetype = "dashed", color = "gray60") +
    geom_line(linewidth = 0.8, color = "black") +
    geom_point(size = 2.5, color = "black", fill = "white") +
    ## Arrow markers for clipped points
    geom_segment(
      data = filter(plot_dat, clipped),
      aes(x = true_alpha, xend = true_alpha,
          y = y_max - 8, yend = y_max),
      arrow = arrow(length = unit(0.12, "inches"), type = "closed"),
      linewidth = 0.5, color = "black"
    ) +
    scale_shape_manual(values = c(16, 17, 15)) +
    scale_linetype_manual(values = c("solid", "dashed", "dotted")) +
    scale_x_continuous(breaks = sort(unique(relbias_dat$true_alpha))) +
    coord_cartesian(ylim = c(-20, y_max)) +
    labs(
      x = expression(paste("True ", alpha)),
      y = "Relative bias (%)",
      linetype = NULL, shape = NULL
    ) +
    theme_minimal(base_size = 12) +
    theme(
      legend.position = "bottom",
      panel.grid.minor = element_blank()
    )

  ggsave("results/figures/simulation/fig-relbias-by-alpha.png", p2, width = 7, height = 5, dpi = 200)
}

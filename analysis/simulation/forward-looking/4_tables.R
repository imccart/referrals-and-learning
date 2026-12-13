## Appendix table of the simulation results: for each design, the mean (SD
## across datasets) of alpha under each estimator and the mean deviation of
## the familiarity coefficients from the truth under myopic and fitted

summaries <- bind_rows(
  read_csv("analysis/simulation/forward-looking/summary.csv", show_col_types = FALSE) %>% mutate(design = "A"),
  read_csv("analysis/simulation/forward-looking/summary-scale.csv", show_col_types = FALSE) %>% mutate(design = "B"),
  read_csv("analysis/simulation/forward-looking/summary-sweep.csv", show_col_types = FALSE) %>% mutate(design = "C")) %>%
  select(design, base_failure, alpha, eta, estimator, mean_alpha_hat, sd_alpha_hat, kappa_dev) %>%
  pivot_wider(names_from = estimator, values_from = c(mean_alpha_hat, sd_alpha_hat, kappa_dev)) %>%
  arrange(design, base_failure, alpha, eta) %>%
  mutate(label = if_else(design == "C", sprintf("$\\alpha = %g$, failure rate %g", alpha, base_failure),
                         sprintf("$\\alpha = %g$, $\\eta = %g$", alpha, eta)),
         row = sprintf("%s & %g & %.3f (%.3f) & %.3f (%.3f) & %.3f (%.3f) & %.3f & %.3f \\\\", label, alpha,
                       mean_alpha_hat_myopic, sd_alpha_hat_myopic, mean_alpha_hat_dp_exact, sd_alpha_hat_dp_exact,
                       mean_alpha_hat_fitted, sd_alpha_hat_fitted, kappa_dev_myopic, kappa_dev_fitted))

panel <- function(d, title) c(sprintf("\\multicolumn{7}{l}{\\emph{%s}} \\\\", title), "\\hline", summaries$row[summaries$design == d])

writeLines(c(" & & \\multicolumn{3}{c}{$\\hat\\alpha$, mean (SD)} & \\multicolumn{2}{c}{Familiarity error} \\\\",
             "\\cline{3-5} \\cline{6-7}",
             "Design & True $\\alpha$ & Myopic & Exact DP & Fitted DP & Myopic & Fitted DP \\\\",
             "\\hline\\hline",
             panel("A", "A. Five surgeons at the paper's estimates (20 datasets per row)"),
             "\\hline",
             panel("B", "B. 57 surgeons (5 datasets per row)"),
             "\\hline",
             panel("C", "C. Five surgeons, $\\eta = 1$, value of experimenting varied (10 datasets per row)"),
             "\\hline\\hline"),
           "results/tables/FWD_Simulation.tex")

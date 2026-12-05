## Monte Carlo on the finite-sample recovery of alpha by the myopic model
## (appendix figures on bias and relative bias). Run from the project root.
## Each configuration runs as its own R process so memory is freed between
## them, a configuration with a results file is skipped, and the run can be
## interrupted and restarted.

pacman::p_load(tidyverse, survival)
source("analysis/simulation/alpha-recovery/1-functions.R")

## the design: the quality weight, the base failure rate, and the dispersion
## of failure rates across specialists, with the dispersion below the base
## rate; market size and the estimation window match the data
configs <- expand_grid(base_failure_rate = c(0.05, 0.09, 0.15),
                       failure_sd = c(0.01, 0.02, 0.03, 0.05),
                       true_alpha = c(0.05, 0.10, 0.15, 0.20, 0.30, 0.40, 0.60),
                       eta = 1) %>%
  filter(failure_sd < base_failure_rate) %>%
  mutate(config_id = row_number(),
         n_pcp = 50, n_spec = 10, n_years = 6, burnin_years = 10, refs_per_pcp_year = 15, true_pi = -0.07)
write_csv(configs, "analysis/simulation/alpha-recovery/configs.csv")

dir.create("analysis/simulation/alpha-recovery/results", showWarnings = FALSE)
for (i in configs$config_id) {
  if (file.exists(sprintf("analysis/simulation/alpha-recovery/results/config_%03d.csv", i))) next
  exit_code <- system2(file.path(R.home("bin"), "Rscript"),
                       args = c("analysis/simulation/alpha-recovery/run-one-config.R", i), stdout = "", stderr = "")
  if (exit_code != 0) cat(sprintf("configuration %d failed (exit code %d)\n", i, exit_code))
}

list.files("analysis/simulation/alpha-recovery/results", pattern = "^config_.*\\.csv$", full.names = TRUE) %>%
  lapply(read_csv, show_col_types = FALSE) %>%
  bind_rows() %>%
  write_csv("analysis/simulation/alpha-recovery/results-raw.csv")

source("analysis/simulation/alpha-recovery/3-summarize.R")

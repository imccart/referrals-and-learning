## One configuration of the Monte Carlo, run as its own process by _main.R:
## Rscript analysis/simulation/alpha-recovery/run-one-config.R <config_id>
## Fifty replications, each a simulated market and the myopic estimate on
## it, written to results/config_<id>.csv.

pacman::p_load(tidyverse, survival)
source("analysis/simulation/alpha-recovery/1-functions.R")

config_id <- as.integer(commandArgs(trailingOnly = TRUE)[1])
cfg <- read_csv("analysis/simulation/alpha-recovery/configs.csv", show_col_types = FALSE) %>%
  filter(config_id == !!config_id) %>%
  as.list()

t0 <- Sys.time()
res <- bind_rows(lapply(1:50, function(r) run_one_replication(r, cfg, eta = 1, n_alts = 9)))
cat(sprintf("configuration %d: failure %.2f, sd %.2f, alpha %.2f: %d/50 converged, %.0fs\n",
            config_id, cfg$base_failure_rate, cfg$failure_sd, cfg$true_alpha,
            sum(res$converged, na.rm = TRUE), as.numeric(Sys.time() - t0, units = "secs")))
write_csv(res, sprintf("analysis/simulation/alpha-recovery/results/config_%03d.csv", config_id))

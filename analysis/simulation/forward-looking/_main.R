## Myopic, exact dynamic, and fitted-DP estimators on simulated datasets,
## each generated from the exact solution: five-surgeon datasets at the
## paper's estimates, datasets at the data's choice-set size, and a sweep
## over the value of experimenting. The logit, the profile, and the fitted
## estimator are the data's own code (analysis/vrdc/_programs.R).
## matrixStats loads before tidyverse so that dplyr's count() wins.

pacman::p_load(matrixStats, nnet, tidyverse)
source("analysis/vrdc/_programs.R")
source("analysis/simulation/forward-looking/dp.R")
source("analysis/simulation/forward-looking/simulate.R")
source("analysis/simulation/forward-looking/estimators.R")
source("analysis/simulation/forward-looking/fitted-full.R")
source("analysis/simulation/forward-looking/calibration.R")

## 1 to 5 are done (results*.csv, summary*.csv); only the full-utility design runs
# source("analysis/simulation/forward-looking/1_markets.R")
# source("analysis/simulation/forward-looking/2_markets-scale.R")
# source("analysis/simulation/forward-looking/3_markets-sweep.R")
# source("analysis/simulation/forward-looking/4_tables.R")
# source("analysis/simulation/forward-looking/5_stationary.R")
source("analysis/simulation/forward-looking/6_full-utility.R")

# Makes the plots in images/ from results/csv/.   usage: Rscript plots.R
# requests.py --csv writes the CSV files. Needs ggplot2, data.table and jsonlite.

library(ggplot2)
library(data.table)

runs <- data.table(
  run = c("master-late", "p11924-late", "both-late", "master", "p11924", "p11925", "both"),
  version = c("Master", "#11924", "Both PRs", "Master", "#11924", "#11925", "Both PRs"),
  peers = c(rep("10% bad peers", 3), rep("All peers honest", 4)))

read.runs <- function(kind) {
  x <- rbindlist(lapply(runs$run, function(r) {
    data.table(run = r, read.csv(paste0("results/csv/", r, "-", kind, ".csv.gz")))
  }))
  x <- merge(x, runs, by = "run")
  x[, version := factor(version, levels = c("Master", "#11924", "#11925", "Both PRs"))]
  x[, peers := factor(peers, levels = c("10% bad peers", "All peers honest"))]
  x[]
}

arrivals <- read.runs("arrivals")
requests <- read.runs("requests")
stopifnot(!anyNA(arrivals$seconds)) # every tx reached every honest node

# Seconds until 95% of the nodes that were waiting for a tx had it
t95 <- arrivals[, .(t95 = sort(seconds)[ceiling(0.95 * .N)]), by = .(run, version, peers, tx)]

caption <- "130 nodes, one random seed. github.com/plowsof/txrelay-v2-sim"
plot.theme <- theme(legend.position = "top", legend.text = element_text(size = 13),
  legend.title = element_text(size = 13), plot.title = element_text(size = 16),
  axis.text = element_text(size = 12), axis.title = element_text(size = 13),
  strip.text = element_text(size = 13), panel.border = element_rect(fill = NA, colour = "black"))
# Same colour for a version in every plot
version.colours <- scale_colour_manual(name = "monerod version", drop = FALSE,
  values = c("Master" = "#F8766D", "#11924" = "#7CAE00", "#11925" = "#C77CFF", "Both PRs" = "#00BFC4"))
log.seconds <- scale_x_log10(breaks = c(0.5, 1, 2, 3, 5, 10, 20, 30, 60, 100), labels = function(x) format(x, drop0trailing = TRUE, trim = TRUE))
save.png <- function(name, p, height = 800) {
  png(paste0("images/", name, ".png"), width = 800, height = height)
  print(p)
  invisible(dev.off())
}

save.png("arrival-ecdf", ggplot(arrivals, aes(seconds, colour = version)) +
  stat_ecdf(linewidth = 1, pad = FALSE) + facet_grid(peers ~ .) + version.colours + log.seconds +
  coord_cartesian(xlim = c(0.5, 100)) +
  scale_y_continuous(labels = function(x) paste0(100 * x, "%")) +
  labs(title = "Empirical CDF of tx arrival time at honest nodes",
    x = "Seconds since first public broadcast (log scale)", y = "Share of node-tx pairs", caption = caption) + plot.theme)

save.png("t95-density", ggplot(t95, aes(t95, colour = version)) +
  geom_density(linewidth = 1, bw = 0.03, key_glyph = "path") + facet_grid(peers ~ ., scales = "free_y") + version.colours + log.seconds +
  labs(title = "Kernel density estimate of time for a tx to reach 95% of honest nodes",
    x = "Seconds since first public broadcast (log scale)", y = "density", caption = caption) + plot.theme)

print(t95[, .(txs = .N, median = median(t95), percent.over.10s = 100 * mean(t95 > 10)), by = .(peers, version)])

# Share of requests still open after x seconds
open.requests <- requests[, .(seconds = seq(0, 30, 0.1),
  share = 1 - ecdf(seconds)(seq(0, 30, 0.1))), by = .(run, version, peers)]
save.png("open-requests", ggplot(open.requests[peers == "10% bad peers"], aes(seconds, 100 * share, colour = version)) +
  geom_step(linewidth = 1) +
  scale_colour_manual(name = "monerod version", values = c("Master" = "#F8766D", "#11924" = "#7CAE00", "Both PRs" = "#00BFC4")) + scale_x_continuous(breaks = seq(0, 30, 5)) +
  coord_cartesian(ylim = c(0, 12)) +
  labs(title = "Tx requests still open, 10% bad peers",
    x = "Seconds since the request was sent", y = "Percent of requests", caption = caption) + plot.theme, 550)

# Median t95 minus master, with percentile bootstrap intervals over txs
set.seed(314)
boot.median <- function(x) replicate(10000, median(sample(x, replace = TRUE)))
differences <- rbindlist(lapply(levels(t95$peers), function(p) {
  base <- t95[peers == p & version == "Master", t95]
  base.boot <- boot.median(base)
  rbindlist(lapply(setdiff(unique(as.character(t95[peers == p, version])), "Master"), function(v) {
    x <- t95[peers == p & version == v, t95]
    ci <- quantile(boot.median(x) - base.boot, c(0.025, 0.975))
    data.table(peers = p, version = v, difference = median(x) - median(base), lower = ci[1], upper = ci[2])
  }))
}))
differences[, version := factor(version, levels = levels(t95$version))]
print(differences)
fwrite(differences, "results/median-t95-differences.csv")
save.png("median-differences", ggplot(differences, aes(difference, version, colour = version)) +
  geom_vline(xintercept = 0, linetype = "dashed") +
  geom_errorbarh(aes(xmin = lower, xmax = upper), height = 0.25, linewidth = 1) + geom_point(size = 3) +
  facet_wrap(~peers, ncol = 1, scales = "free") + version.colours +
  labs(title = "Change in median time to 95% of nodes, compared with master",
    subtitle = "95% bootstrap confidence intervals over txs, one random seed. The two panels have different scales.",
    x = "Seconds (negative is faster)", y = "", caption = caption) + plot.theme + theme(legend.position = "none"), 550)

# Bytes sent by the whole network for each tx, by message type
bytes <- rbindlist(lapply(runs$run, function(r) {
  sent <- unlist(jsonlite::fromJSON(paste0("results/", r, ".json"))$MB_sent_by_message)
  txs <- jsonlite::fromJSON(paste0("results/", r, ".requests.json"))$txs
  data.table(run = r, message = names(sent), kB = 1000 * sent / txs)
}))
bytes <- merge(bytes, runs, by = "run")
bytes[, version := factor(version, levels = levels(t95$version))]
bytes[, peers := factor(peers, levels = levels(t95$peers))]
save.png("hash-traffic", ggplot(bytes[message == "tx hashes"], aes(version, kB, fill = version)) +
  geom_col(width = 0.6) + geom_text(aes(label = round(kB)), vjust = -0.4, size = 5) +
  facet_wrap(~peers, scales = "free_x") + scale_y_continuous(expand = expansion(mult = c(0, 0.1))) +
  scale_fill_manual(values = c("Master" = "#F8766D", "#11924" = "#7CAE00", "#11925" = "#C77CFF", "Both PRs" = "#00BFC4")) +
  labs(title = "Tx hash announcements sent by the whole network",
    x = "monerod version", y = "kB per tx", caption = caption) + plot.theme + theme(legend.position = "none"), 550)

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

caption <- "130 nodes and 6 seed nodes, one random seed. github.com/plowsof/txrelay-v2-sim"
plot.theme <- theme(legend.position = "top", legend.text = element_text(size = 13),
  legend.title = element_text(size = 13), plot.title = element_text(size = 16), plot.subtitle = element_text(size = 12),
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
  labs(title = "How quickly honest nodes receive a tx",
    subtitle = "Height of a line = share of deliveries finished by that time. Higher and further left is better.",
    x = "Seconds since first public broadcast (log scale)", y = "Share of deliveries (one per tx and node)", caption = caption) + plot.theme)

save.png("t95-density", ggplot(t95, aes(t95, colour = version)) +
  geom_density(linewidth = 1, bw = 0.03, key_glyph = "path") + facet_grid(peers ~ ., scales = "free_y") + version.colours + log.seconds +
  labs(title = "How long each tx takes to reach 95% of honest nodes",
    subtitle = "A smoothed histogram: a high curve means many txs took about that long. Two humps = two groups of txs.\nHeights are comparable within a panel, not between panels.",
    x = "Seconds since first public broadcast (log scale)", y = "More txs \u2192", caption = paste("Kernel density estimate, bandwidth 0.03 on the log10 scale.", caption)) + plot.theme)

# Share of requests still open after x seconds
open.requests <- requests[, .(seconds = seq(0, 30, 0.1),
  share = 1 - ecdf(seconds)(seq(0, 30, 0.1))), by = .(run, version, peers)]
save.png("open-requests", ggplot(open.requests[peers == "10% bad peers"], aes(seconds, 100 * share, colour = version)) +
  geom_step(linewidth = 1) +
  scale_colour_manual(name = "monerod version", values = c("Master" = "#F8766D", "#11924" = "#7CAE00", "Both PRs" = "#00BFC4")) + scale_x_continuous(breaks = seq(0, 30, 5)) +
  coord_cartesian(ylim = c(0, 12)) +
  labs(title = "Tx requests still waiting for an answer, 10% bad peers",
    subtitle = "Lower is better. The vertical axis stops at 12.5%: every line starts at 100% and drops within a second.",
    x = "Seconds since the request was sent", y = "Percent of requests", caption = caption) + plot.theme, 550)

# Share of txs that took over 10 s to reach 95% of nodes, with exact (Clopper-Pearson) intervals
stuck <- t95[, {
  ci <- 100 * binom.test(sum(t95 > 10), .N)$conf.int
  .(txs = .N, stuck = sum(t95 > 10), percent = 100 * mean(t95 > 10), lower = ci[1], upper = ci[2])
}, by = .(peers, version)][order(peers, version)]
print(stuck)
fwrite(stuck, "results/stuck-txs.csv")
save.png("stuck-txs", ggplot(stuck, aes(version, percent, colour = version)) +
  geom_errorbar(aes(ymin = lower, ymax = upper), width = 0.25, linewidth = 1) + geom_point(size = 3.5) +
  geom_text(aes(y = upper, label = paste0(round(percent, 1), "%")), vjust = -0.8, size = 5, colour = "black") +
  facet_wrap(~peers, scales = "free_x") + version.colours + scale_y_continuous(limits = c(0, 70), breaks = seq(0, 70, 10)) +
  labs(title = "Txs that took more than 10 seconds to reach 95% of honest nodes",
    subtitle = "Lower is better. Bars are 95% confidence intervals: chance within one run, not between networks.\nBad peers happened to broadcast first 41 of 514 txs on master, 8 of 387 with #11924 and 2 of 340 with both PRs.",
    x = "monerod version", y = "Percent of txs", caption = caption) + plot.theme + theme(legend.position = "none"), 600)

# Median t95 minus master with honest peers, with percentile bootstrap intervals over txs.
# Not useful with bad peers: txs then form two groups and the median jumps between them.
set.seed(314)
boot.median <- function(x) replicate(10000, median(sample(x, replace = TRUE)))
honest <- t95[peers == "All peers honest"]
base <- honest[version == "Master", t95]
base.boot <- boot.median(base)
differences <- rbindlist(lapply(c("#11924", "#11925", "Both PRs"), function(v) {
  x <- honest[version == v, t95]
  ci <- quantile(boot.median(x) - base.boot, c(0.025, 0.975))
  data.table(version = v, difference = median(x) - median(base), lower = ci[1], upper = ci[2])
}))
print(differences)
fwrite(differences, "results/median-t95-differences.csv")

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
  labs(title = "Data spent announcing txs, whole network",
    subtitle = "Lower is better. One run each, so there is no confidence interval.",
    x = "monerod version", y = "kB per tx", caption = caption) + plot.theme + theme(legend.position = "none"), 550)

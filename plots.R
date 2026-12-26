# Makes the plots in images/ from results/csv/.   usage: Rscript plots.R
# requests.py --csv writes the CSV files. Needs ggplot2, data.table and jsonlite.

library(ggplot2)
library(data.table)

runs <- data.table(
  run = c("master-late", "p11924-late", "both-late", "master-silent", "p11924-silent", "both-silent",
    "master-slow", "p11924-slow", "both-slow", "master", "p11924", "p11925", "both"),
  version = c(rep(c("Master", "#11924", "Both PRs"), 3), "Master", "#11924", "#11925", "Both PRs"),
  peers = c(rep("10% stalling peers", 3), rep("10% silent peers", 3), rep("10% slow peers", 3), rep("All peers normal", 4)))
peer.levels <- unique(runs$peers)

read.runs <- function(kind) {
  x <- rbindlist(lapply(runs$run, function(r) {
    data.table(run = r, read.csv(paste0("results/csv/", r, "-", kind, ".csv.gz")))
  }))
  x <- merge(x, runs, by = "run")
  x[, version := factor(version, levels = c("Master", "#11924", "#11925", "Both PRs"))]
  x[, peers := factor(peers, levels = peer.levels)]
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
    x = "Seconds since first public broadcast (log scale)", y = "Share of deliveries (one per tx and node)", caption = caption) + plot.theme, 1300)

save.png("t95-density", ggplot(t95, aes(t95, colour = version)) +
  geom_density(linewidth = 1, bw = 0.03, key_glyph = "path") + facet_grid(peers ~ ., scales = "free_y") + version.colours + log.seconds +
  labs(title = "How long each tx takes to reach 95% of honest nodes",
    subtitle = "A smoothed histogram: a high curve means many txs took about that long. Two humps = two groups of txs.\nHeights are comparable within a panel, not between panels.",
    x = "Seconds since first public broadcast (log scale)", y = "More txs \u2192", caption = paste("Kernel density estimate, bandwidth 0.03 on the log10 scale.", caption)) + plot.theme, 1300)

# Share of requests still open after x seconds
open.requests <- requests[, .(seconds = seq(0, 30, 0.1),
  share = 1 - ecdf(seconds)(seq(0, 30, 0.1))), by = .(run, version, peers)]
save.png("open-requests", ggplot(open.requests[peers %in% peer.levels[1:2]], aes(seconds, 100 * share, colour = version)) +
  geom_step(linewidth = 1) + facet_grid(peers ~ .) +
  scale_colour_manual(name = "monerod version", values = c("Master" = "#F8766D", "#11924" = "#7CAE00", "Both PRs" = "#00BFC4")) + scale_x_continuous(breaks = seq(0, 30, 5)) +
  coord_cartesian(ylim = c(0, 12)) +
  labs(title = "Tx requests still waiting for an answer",
    subtitle = "Lower is better. The vertical axis stops at 12.5%: every line starts at 100% and drops within a second.",
    x = "Seconds since the request was sent", y = "Percent of requests", caption = caption) + plot.theme, 800)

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
    subtitle = "Lower is better. Bars are 95% confidence intervals: chance within one run, not between networks.",
    x = "monerod version", y = "Percent of txs", caption = caption) + plot.theme + theme(legend.position = "none"), 900)

# Median t95 minus master with honest peers, with percentile bootstrap intervals over txs.
# Not useful with bad peers: txs then form two groups and the median jumps between them.
set.seed(314)
boot.median <- function(x) replicate(10000, median(sample(x, replace = TRUE)))
honest <- t95[peers == "All peers normal"]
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
    x = "monerod version", y = "kB per tx", caption = caption) + plot.theme + theme(legend.position = "none"), 850)

# Full copies of a tx beyond the one each node needs
copies <- rbindlist(lapply(runs$run, function(r) {
  data.table(run = r, extra = 100 * (jsonlite::fromJSON(paste0("results/", r, ".json"))$copies_per_node_per_tx - 1))
}))
copies <- merge(copies, runs, by = "run")
copies[, version := factor(version, levels = levels(t95$version))]
copies[, peers := factor(peers, levels = levels(t95$peers))]
save.png("extra-copies", ggplot(copies, aes(version, extra, fill = version)) +
  geom_col(width = 0.6) + geom_text(aes(label = round(extra)), vjust = -0.4, size = 5) +
  facet_wrap(~peers, scales = "free_x") + scale_y_continuous(expand = expansion(mult = c(0, 0.15))) +
  scale_fill_manual(values = c("Master" = "#F8766D", "#11924" = "#7CAE00", "#11925" = "#C77CFF", "Both PRs" = "#00BFC4")) +
  labs(title = "Txs downloaded more often than needed",
    subtitle = "Lower is better. 0 would mean that every node received every tx exactly once.",
    x = "monerod version", y = "Extra copies per 100 deliveries", caption = caption) + plot.theme + theme(legend.position = "none"), 850)

# How the requests that a silent peer held for over 5 s ended. Only a timeout counts against the peer.
held <- requests[peers == "10% silent peers" & seconds > 5]
held[, how := fcase(ended == "timeout", "Timed out: counts against the peer",
  ended == "other_peer_delivered", "Another peer delivered: not counted", default = "Connection closed")]
held <- held[, .(requests = .N), by = .(version, how)]
held[, how := factor(how, levels = c("Connection closed", "Another peer delivered: not counted", "Timed out: counts against the peer"))]
print(held)
drops <- rbindlist(lapply(runs[peers == "10% silent peers", run], function(r) {
  n <- jsonlite::fromJSON(paste0("results/", r, ".json"))$events_whole_run$peers_dropped
  data.table(run = r, drops = n)
}))
drops <- merge(drops, runs, by = "run")
drops[, version := factor(version, levels = levels(t95$version))]
drops <- merge(drops, held[, .(top = sum(requests)), by = version], by = "version")
save.png("silent-peers-kept", ggplot(held, aes(version, requests)) +
  geom_col(aes(fill = how), width = 0.6) +
  geom_text(data = drops, aes(y = top, label = paste("peers dropped", drops, "times")), vjust = -0.6, size = 5) +
  scale_fill_manual(name = NULL, values = c("grey60", "#E69F00", "#0072B2"), guide = guide_legend(nrow = 3, reverse = TRUE)) +
  scale_y_continuous(expand = expansion(mult = c(0, 0.12))) +
  labs(title = "How requests held by silent peers for over 5 seconds ended",
    subtitle = "A node drops a peer after enough timeouts. With #11924 most of them never count, so the peer stays.",
    x = "monerod version", y = "Requests", caption = caption) + plot.theme, 650)

# The proposed patch: the same scenarios with and without count-silent-peers.patch
patched <- data.table(
  run = c("master-silent", "p11924-silent", "p11924fix-silent", "both-silent", "bothfix-silent",
    "master-slow", "p11924-slow", "p11924fix-slow", "master", "p11924", "p11924fix"),
  version = c("Master", "#11924", "#11924 + patch", "Both PRs", "Both PRs + patch", rep(c("Master", "#11924", "#11924 + patch"), 2)),
  peers = c(rep("10% silent peers", 5), rep("10% slow peers", 3), rep("All peers normal", 3)))
patched <- patched[file.exists(paste0("results/", run, ".requests.json"))]
patched[, version := factor(version, levels = c("Master", "#11924", "#11924 + patch", "Both PRs", "Both PRs + patch"))]
patched[, peers := factor(peers, levels = peer.levels)]
patch.colours <- c("Master" = "#F8766D", "#11924" = "#7CAE00", "#11924 + patch" = "#0B3D91", "Both PRs" = "#00BFC4", "Both PRs + patch" = "#E69F00")
read.patched <- function(kind) {
  merge(rbindlist(lapply(patched$run, function(r) data.table(run = r, read.csv(paste0("results/csv/", r, "-", kind, ".csv.gz"))))), patched, by = "run")
}
arrivals <- read.patched("arrivals")
stopifnot(!anyNA(arrivals$seconds))
save.png("patch-arrivals", ggplot(arrivals[!version %in% c("Both PRs", "Both PRs + patch")], aes(seconds, colour = version)) +
  stat_ecdf(linewidth = 1, pad = FALSE) + facet_grid(peers ~ .) + log.seconds + coord_cartesian(xlim = c(0.5, 60)) +
  scale_colour_manual(name = NULL, values = patch.colours) + scale_y_continuous(labels = function(x) paste0(100 * x, "%")) +
  labs(title = "How quickly nodes receive a tx, with and without the patch",
    subtitle = "Height of a line = share of deliveries finished by that time. Higher and further left is better.",
    x = "Seconds since first public broadcast (log scale)", y = "Share of deliveries (one per tx and node)", caption = caption) + plot.theme, 1000)

drops <- rbindlist(lapply(patched[peers != "All peers normal", run], function(r) {
  n <- jsonlite::fromJSON(paste0("results/", r, ".json"))$events_whole_run$peers_dropped
  data.table(run = r, drops = if (is.null(n)) 0 else n)
}))
drops <- merge(drops, patched, by = "run")
save.png("patch-drops", ggplot(drops, aes(version, drops, fill = version)) +
  geom_col(width = 0.6) + geom_text(aes(label = drops), vjust = -0.4, size = 5) +
  facet_wrap(~peers, scales = "free_x") + scale_fill_manual(values = patch.colours) + scale_y_continuous(expand = expansion(mult = c(0, 0.1))) +
  scale_x_discrete(labels = function(x) sub(" \\+ ", "\n+ ", x)) +
  labs(title = "How often nodes dropped a peer for not answering",
    subtitle = "Silent peers should be dropped. Slow peers are honest and should not be.",
    x = "monerod version", y = "Peers dropped, whole run", caption = caption) + plot.theme + theme(legend.position = "none"), 550)

# Txs are numbered by first broadcast, so equal groups of txs follow the course of the run
stalled <- read.patched("requests")[peers == "10% silent peers"]
stalled[, part := ceiling(6 * tx / max(tx)), by = run]
stalled <- stalled[, .(percent = 100 * mean(seconds > 5)), by = .(version, part)]
print(dcast(stalled, version ~ part, value.var = "percent"))
save.png("patch-stalled", ggplot(stalled, aes(part, percent, colour = version)) +
  geom_line(linewidth = 1) + geom_point(size = 2.5) + scale_colour_manual(name = NULL, values = patch.colours) +
  scale_x_continuous(breaks = 1:6) + scale_y_continuous(limits = c(0, NA)) + guides(colour = guide_legend(nrow = 2)) +
  labs(title = "Requests stuck for over 5 seconds as the run goes on, 10% silent peers",
    subtitle = "Lower is better. A falling line means that silent peers are being dropped.",
    x = "Part of the measured period (each is a sixth of the txs)", y = "Percent of requests", caption = caption) + plot.theme, 550)

patch.table <- arrivals[, .(t95 = sort(seconds)[ceiling(0.95 * .N)]), by = .(peers, version, tx)][,
  .(txs = .N, median = round(median(t95), 2), p95 = round(quantile(t95, 0.95), 2), over.10s = sum(t95 > 10),
    percent.over.10s = round(100 * mean(t95 > 10), 1)), by = .(peers, version)][order(peers, version)]
print(patch.table)
fwrite(patch.table, "results/patch-comparison.csv")

# Four random seeds: does the result hold in other networks?
seeds <- CJ(arm = c("master-silent", "p11924-silent", "p11924fix-silent"), seed = 1:4, sorted = FALSE)
seeds[, run := ifelse(seed == 1, arm, paste0(arm, "-seed", seed))]
seeds[, version := factor(c("master-silent" = "Master", "p11924-silent" = "#11924", "p11924fix-silent" = "#11924 + patch")[arm],
  levels = c("Master", "#11924", "#11924 + patch"))]
by.seed <- rbindlist(lapply(seeds$run, function(r) {
  x <- data.table(read.csv(paste0("results/csv/", r, "-arrivals.csv.gz")))
  stopifnot(!anyNA(x$seconds))
  t95 <- x[, .(t95 = sort(seconds)[ceiling(0.95 * .N)]), by = tx]$t95
  held <- read.csv(paste0("results/csv/", r, "-requests.csv.gz"))$seconds
  data.table(run = r, txs = length(t95), dropped = jsonlite::fromJSON(paste0("results/", r, ".json"))$events_whole_run$peers_dropped,
    stuck.requests = 100 * mean(held > 5), over.10s = 100 * mean(t95 > 10), median = median(t95), p95 = quantile(t95, 0.95))
}))
by.seed <- merge(seeds[, .(run, seed, version)], by.seed, by = "run")[order(seed, version)]
print(by.seed)
fwrite(by.seed[, lapply(.SD, function(v) if (is.double(v)) round(v, 2) else v)], "results/seed-comparison.csv")
measures <- c(dropped = "Silent peers dropped", stuck.requests = "Requests stuck\nover 5 s (%)",
  over.10s = "Txs that took\nover 10 s (%)", median = "Median time to\n95% of nodes (s)")
long <- melt(by.seed, id.vars = c("seed", "version"), measure.vars = names(measures))
long[, label := ifelse(variable == "dropped", round(value), sprintf("%.1f", value))]
save.png("seeds", ggplot(long, aes(version, value, fill = version)) + geom_col(width = 0.75) +
  geom_text(aes(label = label), vjust = -0.35, size = 4.5) +
  facet_grid(variable ~ seed, scales = "free_y", switch = "y", labeller = labeller(variable = measures, seed = function(x) paste("Seed", x))) +
  scale_fill_manual(name = NULL, values = patch.colours) + scale_y_continuous(expand = expansion(mult = c(0, 0.2))) +
  labs(title = "The same test in four different random networks, 10% silent peers",
    subtitle = "Top row: higher is better. Other rows: lower is better. A seed changes who is silent and who connects to whom.",
    x = NULL, y = NULL, caption = "130 nodes and 6 seed nodes, one run per bar. github.com/plowsof/txrelay-v2-sim") + plot.theme +
  theme(axis.text.x = element_blank(), axis.ticks.x = element_blank(), strip.placement = "outside"), 900)

# Tests that start from a ready-made chain: 43 minutes with 136 nodes, 2 hours with blocks, and 1,000 nodes.
# Not comparable with the runs above: the txs start 15 minutes in, not 5 hours, so every node has fresh connections.
ready <- CJ(arm = c("master-silent", "p11924-silent", "p11924fix-silent"), test = c("short", "seed3-short", "2h", "1k"), sorted = FALSE)
ready[, run := paste0(arm, "-", test)]
ready[, version := factor(c("master-silent" = "Master", "p11924-silent" = "#11924", "p11924fix-silent" = "#11924 + patch")[arm],
  levels = c("Master", "#11924", "#11924 + patch"))]
ready[, test := factor(test, levels = c("short", "seed3-short", "2h", "1k"),
  labels = c("136 nodes,\nseed 1", "136 nodes,\nseed 3", "136 nodes,\n2 hours of txs", "1,000 nodes"))]
arrivals <- rbindlist(lapply(ready$run, function(r) {
  x <- data.table(run = r, read.csv(paste0("results/csv/", r, "-arrivals.csv.gz")))
  # Only the 2 hour test has blocks. A block also brings the tx to every node, so leave out txs with a block in their first 90 s.
  # In the few slower ones, the last nodes got the tx from the block.
  if (grepl("2h", r)) {
    x <- merge(x, data.table(read.csv(paste0("results/csv/", r, "-txs.csv.gz"))), by = "tx")[is.na(next_block) | next_block > 90]
    x[is.na(seconds), seconds := next_block]
    x <- x[, .(run, tx, node, seconds)]
  }
  x
}))
stopifnot(!anyNA(arrivals$seconds))
arrivals <- merge(arrivals, ready[, .(run, version, test)], by = "run")
per.tx <- arrivals[, .(t5 = sort(seconds)[ceiling(0.05 * .N)], t95 = sort(seconds)[ceiling(0.95 * .N)]), by = .(test, version, run, tx)]
by.test <- per.tx[, .(txs = .N, median = median(t95), p95 = quantile(t95, 0.95), slowest = max(t95), over.10s = 100 * mean(t95 > 10),
  stalled = 100 * mean(t5 > 10), stalled.txs = sum(t5 > 10)), by = .(test, version, run)]
by.test[, dropped := sapply(run, function(r) jsonlite::fromJSON(paste0("results/", r, ".json"))$events_whole_run$peers_dropped)]
by.test <- by.test[order(test, version)]
print(by.test)
fwrite(by.test[, c(.(run = run, version = version), lapply(.SD, function(v) if (is.double(v)) round(v, 2) else v)),
  .SDcols = c("txs", "dropped", "median", "p95", "slowest", "over.10s", "stalled", "stalled.txs")], "results/ready-chain-comparison.csv")
measures <- c(dropped = "Silent peers dropped", over.10s = "Txs that took\nover 10 s (%)",
  median = "Median time to\n95% of nodes (s)", stalled = "Txs stalled at\nthe start (%)")
long <- melt(by.test, id.vars = c("test", "version"), measure.vars = names(measures))
long[, label := ifelse(variable == "dropped", format(round(value), big.mark = ",", trim = TRUE), sprintf("%.1f", value))]
save.png("ready-chain", ggplot(long, aes(version, value, fill = version)) + geom_col(width = 0.75) +
  geom_text(aes(label = label), vjust = -0.35, size = 4.5) +
  facet_grid(variable ~ test, scales = "free_y", switch = "y", labeller = labeller(variable = measures)) +
  scale_fill_manual(name = NULL, values = patch.colours) + scale_y_continuous(expand = expansion(mult = c(0, 0.2))) +
  labs(title = "Shorter tests, a longer one and a bigger one, 10% silent peers",
    subtitle = "Top row: higher is better, compare within a column only. Other rows: lower is better.\nStalled = after 10 s, fewer than 5% of the nodes had the tx.",
    x = NULL, y = NULL, caption = "One run per bar. github.com/plowsof/txrelay-v2-sim") + plot.theme +
  theme(axis.text.x = element_blank(), axis.ticks.x = element_blank(), strip.placement = "outside", panel.spacing.y = unit(14, "pt")), 950)

save.png("ready-chain-arrivals", ggplot(arrivals[grepl("2h|1k", run)], aes(seconds, colour = version)) +
  stat_ecdf(linewidth = 1, pad = FALSE) + facet_grid(test ~ .) + log.seconds + coord_cartesian(xlim = c(0.5, 60)) +
  scale_colour_manual(name = NULL, values = patch.colours) + scale_y_continuous(labels = function(x) paste0(100 * x, "%")) +
  labs(title = "How quickly nodes receive a tx: 2 hours of txs, and 1,000 nodes",
    subtitle = "Height of a line = share of deliveries finished by that time. Higher and further left is better. 10% silent peers.",
    x = "Seconds since first public broadcast (log scale)", y = "Share of deliveries (one per tx and node)",
    caption = "One random seed. github.com/plowsof/txrelay-v2-sim") + plot.theme, 800)

over.time <- rbindlist(lapply(ready[grepl("2h", run), run], function(r)
  data.table(run = r, minute = sort(read.csv(paste0("results/csv/", r, "-drops.csv.gz"))$seconds) / 60)[, total := .I]))
over.time <- merge(over.time, ready[, .(run, version)], by = "run")
save.png("drops-over-time", ggplot(over.time, aes(minute, total, colour = version)) + geom_step(linewidth = 1) +
  scale_colour_manual(name = NULL, values = patch.colours) + scale_x_continuous(breaks = seq(0, 140, 20)) +
  labs(title = "Silent peers dropped so far, 2 hours of txs, 136 nodes",
    subtitle = "The txs start at minute 15. Every time a node drops a peer counts once.",
    x = "Simulated minutes", y = "Peers dropped by all nodes together", caption = "One random seed. github.com/plowsof/txrelay-v2-sim") + plot.theme, 550)

# 25 December 2026: the latest version of #11924 (82307fff8), which counts silent peers itself. "First" is fe8ef1440, used above.
latest <- "Latest #11924"
latest.colours <- c("Master" = "#F8766D", "First #11924" = "#7CAE00", "First #11924 + our patch" = "#0B3D91", "Latest #11924" = "#7B3294")
sizes <- c("short" = "136 nodes, seed 1", "seed3-short" = "136 nodes, seed 3", "2h" = "136 nodes, 2 hours of txs", "1k" = "1,000 nodes")
new.runs <- rbind(
  CJ(arm = c("master", "p11924", "p11924fix", "p11924new"), peers = "silent", size = c("short", "seed3-short", "1k"), sorted = FALSE),
  CJ(arm = c("master", "p11924new"), peers = "slow", size = c("short", "1k"), sorted = FALSE),
  CJ(arm = c("master", "p11924new"), peers = "miss20", size = c("2h", "1k"), sorted = FALSE),
  CJ(arm = c("master", "p11924new"), peers = "miss50", size = "2h", sorted = FALSE),
  CJ(arm = c("master", "p9295"), peers = "silent", size = c("short", "seed3-short"), sorted = FALSE)[arm == "p9295"],
  data.table(arm = c("master", "p9295"), peers = "normal", size = "short"))
new.runs[, run := ifelse(peers == "normal", paste0(arm, "-", size), paste0(arm, "-", peers, "-", size))]
new.runs[, version := c("master" = "Master", "p11924" = "First #11924", "p11924fix" = "First #11924 + our patch", "p11924new" = latest, "p9295" = "Master + #9295")[arm]]
new.runs[, version := factor(version, levels = c(names(latest.colours), "Master + #9295"))]
new.runs[, kind := factor(peers, levels = c("normal", "silent", "slow", "miss20", "miss50"),
  labels = c("All peers normal", "10% silent peers", "10% slow peers", "10% miss 20% of requests", "10% miss 50% of requests"))]
new.runs[, size := factor(sizes[size], levels = sizes)]
arrivals <- rbindlist(lapply(new.runs$run, function(r) {
  x <- data.table(run = r, read.csv(paste0("results/csv/", r, "-arrivals.csv.gz")))
  if (grepl("2h", r)) { # as above: leave out txs with a block in their first 90 s
    x <- merge(x, data.table(read.csv(paste0("results/csv/", r, "-txs.csv.gz"))), by = "tx")[is.na(next_block) | next_block > 90]
    x[is.na(seconds), seconds := next_block]
    x <- x[, .(run, tx, node, seconds)]
  }
  x
}))
stopifnot(!anyNA(arrivals$seconds))
arrivals <- merge(arrivals, new.runs[, .(run, version, kind, size)], by = "run")
summary.table <- arrivals[, .(t95 = sort(seconds)[ceiling(0.95 * .N)], last = max(seconds)), by = .(kind, size, version, run, tx)][,
  .(txs = .N, median = median(t95), p95 = quantile(t95, 0.95), slowest = max(t95), over.10s = 100 * mean(t95 > 10), last.node.median = median(last)),
  by = .(kind, size, version, run)][order(kind, size, version)]
whole.run <- lapply(summary.table$run, function(r) jsonlite::fromJSON(paste0("results/", r, ".json")))
summary.table[, dropped := sapply(whole.run, function(j) { n <- j$events_whole_run$peers_dropped; if (is.null(n)) 0L else n })]
summary.table[, copies := sapply(whole.run, function(j) j$copies_per_node_per_tx)]
print(summary.table)
fwrite(summary.table[, c(.(run = run), lapply(.SD, function(v) if (is.double(v)) round(v, 2) else v)),
  .SDcols = c("txs", "dropped", "median", "p95", "slowest", "over.10s", "last.node.median", "copies")], "results/latest-comparison.csv")
date.caption <- "One run per version, 24-25 December 2026. github.com/plowsof/txrelay-v2-sim"

save.png("latest-silent-drops", ggplot(summary.table[kind == "10% silent peers" & version != "Master + #9295"], aes(version, dropped, fill = version)) +
  geom_col(width = 0.75) + geom_text(aes(label = format(dropped, big.mark = ",", trim = TRUE)), vjust = -0.35, size = 5) +
  facet_wrap(~size, scales = "free_y") + scale_fill_manual(name = NULL, values = latest.colours) +
  scale_y_continuous(expand = expansion(mult = c(0, 0.12))) + guides(fill = guide_legend(nrow = 2)) +
  labs(title = "How often nodes dropped a silent peer",
    subtitle = "Higher is better: these peers never answer. Compare within a panel only.",
    x = NULL, y = "Peers dropped, whole run", caption = date.caption) + plot.theme +
  theme(axis.text.x = element_blank(), axis.ticks.x = element_blank()), 550)

save.png("latest-arrivals", ggplot(arrivals[size == "1,000 nodes" & version %in% c("Master", latest)], aes(seconds, colour = version)) +
  stat_ecdf(linewidth = 1, pad = FALSE) + facet_grid(kind ~ .) + log.seconds + coord_cartesian(xlim = c(0.5, 60)) +
  scale_colour_manual(name = NULL, values = latest.colours) + scale_y_continuous(labels = function(x) paste0(100 * x, "%")) +
  labs(title = "How quickly nodes receive a tx, 1,000 nodes",
    subtitle = "Height of a line = share of deliveries finished by that time. Higher and further left is better.",
    x = "Seconds since first public broadcast (log scale)", y = "Share of deliveries (one per tx and node)", caption = date.caption) + plot.theme, 1000)

unreliable <- summary.table[grepl("miss", kind)]
unreliable[, panel := paste0(kind, "\n", size)]
save.png("latest-timeout-drops", ggplot(unreliable, aes(version, dropped, fill = version)) +
  geom_col(width = 0.6) + geom_text(aes(label = dropped), vjust = -0.35, size = 5) + facet_wrap(~panel) +
  scale_fill_manual(values = latest.colours) + scale_y_continuous(expand = expansion(mult = c(0, 0.12))) +
  labs(title = "How often nodes dropped a peer that sometimes times out",
    subtitle = "These peers are honest but slow, and answer some requests only after the 30 s timeout. Lower is better.",
    x = NULL, y = "Peers dropped, whole run", caption = date.caption) + plot.theme + theme(legend.position = "none"), 500)

dandelion <- arrivals[(run %in% new.runs[arm == "p9295", run]) | run %in% c("master-short", "master-silent-short", "master-silent-seed3-short")]
dandelion[, panel := factor(paste0(kind, ", ", sub("136 nodes, ", "", size)))]
save.png("dandelion-speed", ggplot(dandelion, aes(seconds, colour = version)) +
  stat_ecdf(linewidth = 1, pad = FALSE) + facet_grid(panel ~ .) + log.seconds + coord_cartesian(xlim = c(0.5, 100)) +
  scale_colour_manual(name = NULL, values = c("Master" = "#F8766D", "Master + #9295" = "#0072B2")) + scale_y_continuous(labels = function(x) paste0(100 * x, "%")) +
  labs(title = "#9295 (Dandelion++ changes): speed",
    subtitle = "Height of a line = share of deliveries finished by that time. 136 nodes.",
    x = "Seconds since first public broadcast (log scale)", y = "Share of deliveries (one per tx and node)", caption = date.caption) + plot.theme, 1000)

# 25 December 2026: privacy test of #9295. One dot = one simulated network, a line = mean. first-announced.py and privacy.py made the numbers.
stem.names <- c("stemmaster" = "Master", "stemp9295" = "#9295", "stemp9295embargo" = "#9295 + embargo timer change",
  "stemp9295fluff" = "#9295 + fluff timer change", "stemp9295exp" = "#9295 + both changes",
  "stemp9295short" = "#9295 + both changes, shorter embargo")
stem.colours <- setNames(c("#F8766D", "#0072B2", "#009E73", "#E69F00", "#7B3294", "#D55E00"), stem.names)
split.run <- function(x) x[, `:=`(version = factor(stem.names[sub("-.*", "", run)], levels = stem.names), blocking = grepl("-spy-", run),
  network = as.integer(sub(".*seed(\\d+)-.*", "\\1", run)))]
scores <- split.run(fread("results/privacy-scores.csv"))
scores[, right := ifelse(spies == "blocking", announced_right, combined_right)] # both chosen before the runs
scores[, spies := factor(spies, levels = c("quiet 5%", "quiet 10%", "quiet 20%", "quiet 33%", "blocking"),
  labels = c("5% listen", "10% listen", "20% listen", "33% listen", "10% listen\nand swallow txs"))]
privacy.caption <- "1,000 nodes, 25 December 2026. github.com/plowsof/txrelay-v2-sim"
mean.line <- stat_summary(fun = mean, geom = "crossbar", width = 0.6, linewidth = 0.4, position = position_dodge(0.7), show.legend = FALSE)
percent <- scale_y_continuous(labels = function(x) paste0(x, "%"), limits = c(0, NA))
save.png("privacy-sender-named", ggplot(scores[version %in% c("Master", "#9295")], aes(spies, right, colour = version)) +
  geom_point(position = position_jitterdodge(jitter.width = 0.15, dodge.width = 0.7, seed = 1), size = 2.5, alpha = 0.7) + mean.line +
  scale_colour_manual(name = NULL, values = stem.colours) + percent +
  labs(title = "How often spies name the right sender",
    subtitle = "Lower is better. One dot = one of 8 simulated networks, line = their mean.",
    x = "Share of the nodes accepting connections that are spies", y = "Txs where the spies name the right sender", caption = privacy.caption) + plot.theme, 650)

privacy.txs <- split.run(data.table(read.csv("results/csv/privacy-txs.csv.gz")))
save.png("privacy-swallowed-wait", ggplot(privacy.txs[swallowed == 1 & version %in% c("Master", "#9295")], aes(first_announced_s, colour = version)) +
  stat_ecdf(linewidth = 1, pad = FALSE) + scale_colour_manual(name = NULL, values = stem.colours) +
  scale_x_continuous(breaks = seq(0, 180, 20)) + scale_y_continuous(labels = function(x) paste0(100 * x, "%")) +
  labs(title = "How long a swallowed tx waits before it becomes public",
    subtitle = "Only txs that a spy swallowed. Height of a line = share already public by that time. Higher and further left is better.",
    x = "Seconds since the wallet sent it", y = "Share of swallowed txs", caption = paste("8 networks per version.", privacy.caption)) + plot.theme, 600)

per.run <- privacy.txs[network <= 3, .(blocking = blocking[1], timer = 100 * mean(why == "timer"), typical = median(most_nodes_s, na.rm = TRUE),
  minute = 100 * mean(first_announced_s > 60)), by = .(run, version, network)]
timer.changes <- rbind(per.run[blocking == FALSE, .(version, panel = "No spies: seconds until 95% of\nnodes have a typical tx", value = typical)],
  per.run[blocking == FALSE, .(version, panel = "No spies: % of txs that a timer\nmade public too early", value = timer)],
  per.run[blocking == TRUE, .(version, panel = "Swallowing spies: % of all txs not\npublic after 60 s", value = minute)],
  scores[network <= 3 & blocking == TRUE, .(version, panel = "Swallowing spies: % of senders\nnamed right", value = right)])
timer.changes[, panel := factor(panel, levels = unique(panel))]
save.png("privacy-timer-changes", ggplot(timer.changes, aes(version, value, colour = version)) + mean.line +
  geom_point(position = position_jitter(width = 0.12, height = 0, seed = 1), size = 3, alpha = 0.7) + facet_wrap(~panel, scales = "free_y") +
  scale_colour_manual(name = NULL, values = stem.colours) + scale_y_continuous(limits = c(0, NA)) + guides(colour = guide_legend(nrow = 3)) +
  labs(title = "Timer changes on top of #9295",
    subtitle = "Lower is better everywhere. One dot = one of 3 simulated networks, line = their mean.\nThe fluff timer change alone was not run with swallowing spies.",
    x = NULL, y = NULL, caption = privacy.caption) + plot.theme + theme(axis.text.x = element_blank(), axis.ticks.x = element_blank()), 850)

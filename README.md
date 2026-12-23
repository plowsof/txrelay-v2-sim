# Tx relay v2 simulation

Simulated Monero networks that measure transaction relay v2 ([#9933](https://github.com/monero-project/monero/pull/9933))
and two follow-up PRs:

- [#11924](https://github.com/monero-project/monero/pull/11924) asks another peer when the first one does not deliver a tx within a few seconds
- [#11925](https://github.com/monero-project/monero/pull/11925) does not announce a tx to a peer that already announced it

It runs real `monerod` builds under [Shadow](https://shadow.github.io/) with
[monerosim](https://github.com/Fountain5405/monerosim), at a fixed commit plus one small patch.

## Results

Seven runs on 22-23 December 2026, each with 130 nodes and 6 seed nodes, 0.3 txs a second and the same random seed.
"Bad peers" means that 10% of nodes announce txs but send an empty reply 22 to 27 s after each request.
Only honest nodes are counted.

![Empirical CDF of tx arrival time](images/arrival-ecdf.png)

![Kernel density of time to reach 95% of nodes](images/t95-density.png)

With bad peers, txs fall into two groups: those that spread normally and those that get stuck for some nodes. 56% of txs on
master needed more than 10 s to reach 95% of nodes, against 1.6% with #11924 and none with both PRs. The median lands in one
group or the other, so read it together with this plot.

![Tx requests still open](images/open-requests.png)

![Change in median time to 95% of nodes](images/median-differences.png)

![Tx hash announcements](images/hash-traffic.png)

| Run | Txs | Median time to 95% of nodes | Nodes with the tx within 10 s | Copies per node | Hash messages per tx |
|---|---|---|---|---|---|
| Master, bad peers | 514 | 24.7 s | 86.8% | 1.03 | 279 kB |
| #11924, bad peers | 387 | 6.3 s | 98.2% | 1.03 | 259 kB |
| Both PRs, bad peers | 340 | 6.7 s | 99.4% | 1.02 | 159 kB |
| Master | 247 | 3.2 s | 100% | 1.02 | 246 kB |
| #11924 | 247 | 3.2 s | 100% | 1.02 | 247 kB |
| #11925 | 247 | 3.3 s | 100% | 1.03 | 140 kB |
| Both PRs | 247 | 3.2 s | 100% | 1.02 | 137 kB |

- #11924 removes most of the delay that bad peers cause.
- #11925 cuts hash messages by 43% with no measurable slowdown.
- The PRs work together.
- The bad peers were never dropped, in any run.
- No tx was lost.

## Limits

- One random seed, one load and a small network: these are early hints, not conclusions. The confidence intervals cover
  differences between txs, not between networks.
- Shadow does not charge processor time, so slow code or lock contention does not show.
- Bad peers were the first to broadcast 41, 8 and 2 of the txs in the three bad-peer runs. That is chance, and it helped the
  runs with the PRs. Without those txs the medians are 24.5 s, 6.5 s and 6.8 s.
- Not run yet: silent peers, slow honest peers, other seeds, larger networks, churn.

## Run it again

Use a fresh Ubuntu 22.04 VM that you can throw away, as root. The scripts change its kernel and settings. The pilot used
23 threads and 49 to 64 GB of memory. Setup takes about 45 minutes and each pair of runs about 70.

```
./box1-kernel.sh                      # newer kernel for memory merging, then reboots
./box2-build.sh                       # monerosim and the monerod versions; ends with BUILD_OK
./box3-run.sh master-late p11924-late # any names from configs/, two at a time; results in ~/results
```

`ONLY="v1 p11924 both late" ./box2-build.sh` builds just those versions. `v1` is always needed for the wallet.

The files in `configs/` run for longer than the pilot did. The exact settings of each pilot run are in
`results/runs/*/input_config.yaml`; the shorter runs used `SETTLE=120`.

To redraw the plots, run `Rscript plots.R`. `results/csv/` has one row per tx and honest node, and one per tx request;
`requests.py --csv` writes these files from the raw logs.

To test another version, add a `build` line in `box2-build.sh` and its name in `gen.py`.

## Files

| | |
|---|---|
| `gen.py`, `configs/` | write a scenario; the 13 written ones |
| `box1-kernel.sh`, `box2-build.sh`, `box3-run.sh` | prepare, build, run |
| `analyze.py` | spread, copies and bytes |
| `requests.py` | how each tx request ended |
| `plots.R`, `images/` | the plots, made with R from `results/csv/` |
| `noise.py` | whether the difference between two runs is more than chance |
| `source.py` | splits txs by an honest or bad first broadcaster |
| `withhold.patch` | makes the bad peers (simulation only) |
| `instrument.patch` | adds request log lines (simulation only) |
| `monerosim-stop-mining.patch` | lets miners stop at a set time |
| `results/` | numbers, settings and build checksums of each run |

The raw logs are about 1 GB and are not in the repo.

## Licence

BSD 3-Clause, like Monero and monerosim.

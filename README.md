# Tx relay v2 simulation

Simulated Monero networks that measure transaction relay v2 ([#9933](https://github.com/monero-project/monero/pull/9933))
and two follow-up PRs:

- [#11924](https://github.com/monero-project/monero/pull/11924) asks another peer when the first one does not deliver a tx within a few seconds
- [#11925](https://github.com/monero-project/monero/pull/11925) does not announce a tx to a peer that already announced it

It runs real `monerod` builds under [Shadow](https://shadow.github.io/) with
[monerosim](https://github.com/Fountain5405/monerosim), at a fixed commit plus one small patch.

## Results

Thirteen runs on 22-23 December 2026, each with 130 nodes and 6 seed nodes, 0.3 txs a second and the same random seed.
In nine of them, 13 nodes misbehave:

- **Stalling peers** announce txs but send an empty reply 22 to 27 s after each request.
- **Silent peers** announce txs and never answer.
- **Slow peers** are honest, but send each tx 7 to 8 s late.

Stalling and silent peers are not counted in the results. Slow peers are.

In short:

- #11924 greatly cuts the number of txs that get stuck, with all three kinds of peer.
- #11924 has two side effects: silent peers are rarely dropped any more, and slow peers cause some double downloads.
- #11925 cuts the data spent on announcements by 41 to 44%, with no measurable slowdown.
- With normal peers, neither PR is measurably faster or slower than master.
- The PRs work together, and no tx was lost in any run.

### How quickly nodes receive a tx

![Share of deliveries finished by each second](images/arrival-ecdf.png)

The height of a line is the share of deliveries finished by that time. A flat part means that nodes are waiting for a peer
that does not deliver.

### Txs that get stuck

![Txs that took more than 10 seconds to reach 95% of nodes](images/stuck-txs.png)

![Smoothed histogram of the time to reach 95% of nodes](images/t95-density.png)

This is a smoothed histogram (a kernel density estimate): a high curve means that many txs took about that long. There are
two humps when a tx either spreads normally or gets stuck for some nodes. #11924 moves the second hump to about 7 s.

### Why they get stuck

![Tx requests still waiting for an answer](images/open-requests.png)

A node asks one peer for a tx and waits. On master it waits until the peer answers or 30 s have passed. With #11924 it asks
another peer after 5 s.

### Silent peers are rarely dropped with #11924

![How requests held by silent peers ended](images/silent-peers-kept.png)

A node drops a peer that misses more than 70% of its requests, after at least five. Only a request that times out after 30 s
counts as missed. With #11924 another peer usually delivers first. `remove_request` then deletes the request to the silent
peer without counting it, so 83% of the requests held for over 5 s never count.

Silent peers were dropped 212 times on master, 28 times with #11924 and 68 times with both PRs. They stay connected and hold
up more txs, so the median time to 95% of nodes is worse than on master (7.0 s against 4.2 s), although far fewer txs take
over 10 s.

### Proposed patch for silent peers

[`count-silent-peers.patch`](count-silent-peers.patch) applies on top of #11924. It adds 36 lines to the request manager and
three unit tests. When a backup delivers a tx, the node remembers the oldest request that the first peer has not answered:

- no answer within 30 s counts as a missed request, as on master
- a late answer changes nothing, so slow honest peers are not punished

The backup after 5 s stays as it is. All 34 request manager tests pass with the patch. Without it, the new test for a silent
peer fails. **It has not been run in a simulated network yet.**

It does not help against stalling peers, because their empty reply still counts as an answer, and it does not reduce double
downloads.

### Double downloads

![Extra copies per 100 deliveries](images/extra-copies.png)

When a slow peer takes more than 5 s, #11924 asks a second peer and the tx can arrive twice.

### Data spent on announcements

![Data spent announcing txs](images/hash-traffic.png)

### All runs

| Run | Txs | Median time to 95% of nodes | Slowest 5% of txs take over | Nodes with the tx within 10 s | Copies per node | Hash messages per tx |
|---|---|---|---|---|---|---|
| Master, stalling peers | 514 | 24.7 s | 38.2 s | 86.8% | 1.03 | 279 kB |
| #11924, stalling peers | 387 | 6.3 s | 8.5 s | 98.2% | 1.03 | 259 kB |
| Both PRs, stalling peers | 340 | 6.7 s | 8.6 s | 99.4% | 1.02 | 159 kB |
| Master, silent peers | 341 | 4.2 s | 35.6 s | 95.6% | 1.02 | 268 kB |
| #11924, silent peers | 341 | 7.0 s | 12.0 s | 94.4% | 1.02 | 265 kB |
| Both PRs, silent peers | 341 | 6.6 s | 10.0 s | 94.8% | 1.02 | 157 kB |
| Master, slow peers | 342 | 9.2 s | 14.4 s | 88.7% | 1.03 | 262 kB |
| #11924, slow peers | 340 | 6.9 s | 12.5 s | 92.6% | 1.10 | 266 kB |
| Both PRs, slow peers | 340 | 7.0 s | 12.7 s | 92.8% | 1.12 | 148 kB |
| Master | 247 | 3.2 s | 4.5 s | 100% | 1.02 | 246 kB |
| #11924 | 247 | 3.2 s | 4.3 s | 100% | 1.02 | 247 kB |
| #11925 | 247 | 3.3 s | 4.2 s | 100% | 1.03 | 140 kB |
| Both PRs | 247 | 3.2 s | 4.5 s | 100% | 1.02 | 137 kB |

- With normal peers, every 95% interval for the change in the median includes zero
  ([numbers](results/median-t95-differences.csv)).
- Stalling peers were never dropped, in any run: their empty reply counts as an answer.

## Limits

- One random seed, one load and a small network: these are early hints, not conclusions. The confidence intervals cover
  differences between txs, not between networks.
- Shadow does not charge processor time, so slow code or lock contention does not show.
- A bad peer was sometimes the first to broadcast a tx, which no version can fix quickly. This is chance, and it differs
  between runs: 41, 8 and 2 txs with stalling peers, and 0, 15 and 17 with silent peers (master, #11924, both PRs). Without
  those txs the medians are 24.5, 6.5 and 6.8 s with stalling peers, and 4.4, 7.0 and 6.6 s with silent peers.
- Not run yet: other seeds, larger networks, churn.

## Run it again

Use a fresh Ubuntu 22.04 VM that you can throw away, as root. The scripts change its kernel and settings. These runs
used 23 threads and 49 to 64 GB of memory. Setup takes about 45 minutes and each pair of runs 70 to 120.

```
./box1-kernel.sh                      # newer kernel for memory merging, then reboots
./box2-build.sh                       # monerosim and the monerod versions; ends with BUILD_OK
./box3-run.sh master-late p11924-late # any names from configs/, two at a time; results in ~/results
```

`ONLY="v1 p11924 both late" ./box2-build.sh` builds just those versions. `v1` is always needed for the wallet.

The files in `configs/` run for longer than these runs did. The exact settings of each run are in
`results/runs/*/input_config.yaml`; the shorter runs used `SETTLE=120`.

To redraw the plots, run `Rscript plots.R`. `results/csv/` has one row per tx and honest node, and one per tx request;
`requests.py --csv` writes these files from the raw logs.

To test another version, add a `build` line in `box2-build.sh` and its name in `gen.py`.

## Files

| | |
|---|---|
| `gen.py`, `configs/` | write a scenario; the 20 written ones |
| `box1-kernel.sh`, `box2-build.sh`, `box3-run.sh` | prepare, build, run |
| `analyze.py` | spread, copies and bytes |
| `requests.py` | how each tx request ended |
| `plots.R`, `images/` | the plots, made with R from `results/csv/` |
| `noise.py` | whether the difference between two runs is more than chance |
| `source.py` | splits txs by an honest or bad first broadcaster |
| `withhold.patch` | makes the stalling (`late`) and silent peers (simulation only) |
| `slow.patch` | makes the slow peers (simulation only) |
| `count-silent-peers.patch` | proposed change to #11924, see above |
| `instrument.patch` | adds request log lines (simulation only) |
| `monerosim-stop-mining.patch` | lets miners stop at a set time |
| `results/` | numbers, settings and build checksums of each run |

The raw logs are about 1.6 GB and are not in the repo.

## Licence

BSD 3-Clause, like Monero and monerosim.

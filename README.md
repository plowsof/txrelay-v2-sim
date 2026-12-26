# Tx relay v2 simulation

Simulated Monero networks that measure transaction relay v2 ([#9933](https://github.com/monero-project/monero/pull/9933))
and two follow-up PRs:

- [#11924](https://github.com/monero-project/monero/pull/11924) asks another peer when the first one does not deliver a tx within a few seconds
- [#11925](https://github.com/monero-project/monero/pull/11925) does not announce a tx to a peer that already announced it

It also tests [#9295](#9295-dandelion), which changes Dandelion++.

It runs real `monerod` builds under [Shadow](https://shadow.github.io/) with
[monerosim](https://github.com/Fountain5405/monerosim), at a fixed commit plus one small patch.

## Latest version of #11924

On 24 December #11924 was updated ([`82307fff8`](https://github.com/monero-project/monero/commit/82307fff8121c1c87218b8e2a91b567b9f53cdd1)).
It now counts requests that a silent peer never answers, which is what [our patch](#proposed-patch-for-silent-peers) did for the
first version. So we ran the silent and slow peer tests again, and added peers that sometimes time out.

- **Silent peers are dropped again,** about as often as on master.
- **Slow peers that always answer are never dropped.**
- **Peers that sometimes time out** are dropped about as rarely as on master when they miss 20% of requests: 2 to 4 times per
  run, against 0 to 3. At 50% they were dropped 99 times, against 65 on master, in one run each.
- **Fewer txs take over 10 s,** with every kind of bad peer.

### Silent peers

![How often nodes dropped a silent peer](images/latest-silent-drops.png)

### Slow peers, and peers that sometimes time out

Slow peers send each tx 7 to 8 s late. The others do that too, and also answer 20% or 50% of requests only after 35 s, past
the 30 s timeout. They are honest, so they should stay connected.

![How often nodes dropped a peer that sometimes times out](images/latest-timeout-drops.png)

In all these runs, every dropped peer was one of the unreliable ones: no reliable peer was cut off. At 50%, most drops hit the same
two peers, the only unreliable ones that accept incoming connections and so have many: 60 of the 65 on master, 82 of the 99 with
#11924. A peer is dropped when it misses more than 70% of at least five requests. That rule is the same in both versions, but
with #11924 these peers got about 20% more requests. The gap between 65 and 99 may also be partly chance.

### Speed with 1,000 nodes

![How quickly nodes receive a tx with 1,000 nodes](images/latest-arrivals.png)

| Test | Typical T95: master | #11924 | Slowest 5%: master | #11924 | Txs over 10 s: master | #11924 |
|---|---|---|---|---|---|---|
| Silent, 136 nodes, seed 1 | 3.9 s | 4.1 s | 39.4 s | 8.6 s | 25.9% | 4.2% |
| Silent, 136 nodes, seed 3 | 3.8 s | 4.2 s | 39.0 s | 7.8 s | 25.7% | 0.2% |
| Silent, 1,000 nodes | 4.7 s | 5.0 s | 37.6 s | 9.2 s | 23.4% | 4.2% |
| Slow, 136 nodes | 9.1 s | 7.1 s | 13.8 s | 9.8 s | 19.7% | 4.4% |
| Slow, 1,000 nodes | 9.6 s | 7.7 s | 11.9 s | 12.5 s | 27.1% | 8.2% |
| Miss 20%, 136 nodes, 2 hours | 9.0 s | 6.8 s | 32.4 s | 11.6 s | 20.9% | 6.3% |
| Miss 20%, 1,000 nodes | 9.6 s | 7.7 s | 17.4 s | 14.2 s | 32.4% | 9.1% |
| Miss 50%, 136 nodes, 2 hours | 9.0 s | 6.9 s | 35.6 s | 11.8 s | 35.1% | 7.2% |

T95 is the time until 95% of nodes have a tx. The 2 hour tests leave out txs with a block in their first 90 s. The price is some double downloads: 1.07 to 1.11 copies per node instead of 1.00
to 1.05 with slow peers and peers that time out. With slow peers and 1,000 nodes, the slowest 5% of txs were not faster.

One run per version and test, so small differences are chance. The 1,000-node runs of 25 December had proof of work turned off
([`fake-pow.patch`](fake-pow.patch)) and started nodes in groups, to save memory. The older 1,000-node runs did not. A 136-node
run with these changes gave similar speeds (3.9 s against 4.1 s for a typical tx). All numbers: [latest-comparison.csv](results/latest-comparison.csv).

## #9295 (Dandelion++)

[#9295](https://github.com/monero-project/monero/pull/9295) changes how long a tx stays in its quiet first phase, where nodes
pass it along one at a time to hide the sender. We compared it with master on 8 simulated networks of 1,000 nodes, in two ways:

- **Listening spies:** nobody misbehaves, and afterwards we pick random nodes and count how often they could name the sender.
- **Swallowing spies:** 10% of the nodes that accept connections also throw away every tx they get in the quiet phase. A timer
  on an earlier node then has to make the tx public.

### Results

- **Spies name the sender about as often.** #9295 did not make the sender harder to find in this test. With 5% or 10% of nodes
  listening it was slightly worse, by 0.6 points. With more spies, or swallowing ones, the difference could be chance.
- **More txs are swallowed,** because the quiet phase is longer: 42.5%, against 33.0% on master.
- **A swallowed tx is usually public much sooner, but the worst cases take longer.** Half are public after about 10 s, against
  35 s on master. But 3.1% of all txs took over 60 s, against almost none on master, and the slowest took 3 minutes.
- **Timers often end the quiet phase too early.** Without spies this happened to 13.3% of txs, and never on master.
- **Speed without spies is about the same:** 95% of nodes have a typical tx after 5.1 s, against 4.9 s.

![How often spies name the right sender](images/privacy-sender-named.png)

| Right sender named | Master | #9295 | Difference in points (95% interval) |
|---|---|---|---|
| 5% listen | 4.6% | 5.2% | +0.6 (+0.4 to +0.7) |
| 10% listen | 9.5% | 10.1% | +0.6 (+0.2 to +1.0) |
| 20% listen | 18.5% | 19.2% | +0.7 (0.0 to +1.4) |
| 33% listen | 30.4% | 31.2% | +0.8 (-0.4 to +2.0) |
| 10% listen and swallow txs | 8.7% | 10.3% | +1.5 (-0.6 to +3.7) |

Spies mostly win when the first node the sender passes the tx to is a spy. Timers hardly change that.

![How long a swallowed tx waits before it becomes public](images/privacy-swallowed-wait.png)

### Two suggested timer changes

Two changes were suggested in the discussion of #9295: an embargo timer that is truly exponential and not rounded to whole
seconds, and exponential fluff timers. [Our patch](pr-9295-exponential.patch) does both. We also tested each one alone, on the
first 3 networks.

![The two timer changes](images/privacy-timer-changes.png)

- **The fluff timer change makes txs spread faster.** 95% of nodes have a typical tx after 4.3 s, against 5.1 s with #9295 as it
  is. This was clear in all 3 networks.
- **The embargo timer change may cut early timers,** to 9.6% of txs from 12.8%. With both changes it was 11.8%. Three networks are
  too few to be sure.
- **Swallowed txs still wait too long sometimes.** With both changes 2.5% of all txs took over 60 s, against 3.1%.
- **With swallowing spies the sender was named less often** with both changes: 7.2%, against 12.3%. This could be chance.
- **With listening spies neither change made a clear difference.**

### A shorter embargo timer

The two changes do not fix the long waits, so we tried [one more](pr-9295-short-embargo.patch) on top of both: an embargo timer
of at least 5 s, plus 20 s on average. The 5 s keep timers from going off while a tx is still moving normally. The shorter
average makes a swallowed tx public sooner. We ran it on the first 3 networks without spies and the first 5 with swallowing
spies. Before the runs we chose the share of txs that take over 60 s as the main number.

| Same networks | Master | #9295 | Shorter embargo |
|---|---|---|---|
| All txs, 10% of nodes swallow: not public after 60 s | 0.0% | 2.8% | 0.3% |
| Swallowed txs: typical wait until public | 35 s | 10 s | 10 s |
| Swallowed txs: 95% are public after | 46 s | 73 s | 34 s |
| Longest wait | 58 s | 182 s | 122 s |
| No spies: timer made the tx public too early | 0% | 12.8% | 0% of 1,223 txs |
| Swallowing spies name the sender | 10.0% | 11.0% | 9.4% |

- **It fixes most of the long waits and all the early timers** in this test.
- **It does not make the sender easier or harder to name.** The differences are within chance, with both kinds of spies.
- **Real networks are slower in places.** The 5 s were chosen for delays like the ones simulated here. If hops take much longer,
  some timers would go off early again.

### Limits of this test

- The spies use simple rules and look at one tx at a time. Better spies would name more senders.
- Only nodes that accept incoming connections can be spies. In each network 50 wallets send all txs, and a node keeps the same
  route for about 10 minutes, so txs from one sender are not independent. The intervals therefore compare whole networks.
- The 33% level was added after we had seen the first two networks. The other levels and the scoring were fixed before.
- Many differences were compared, so one that is only just outside chance means little.
- Without #11924 or #11925, with proof of work off, and only in simulation.

Numbers: [privacy-scores.csv](results/privacy-scores.csv) per run, [privacy-txs.csv.gz](results/csv/privacy-txs.csv.gz) per tx.

### Earlier speed test

![Speed with #9295](images/dandelion-speed.png)

On 136 nodes with normal peers, 95% of nodes had a typical tx after 3.2 s, against 3.3 s on master. With silent peers, 27 to 33%
of txs took over 10 s, against 26% on master. That is one run per network, so no clear effect.

## Results for the first version of #11924

These runs used [`fe8ef1440`](https://github.com/monero-project/monero/commit/fe8ef144042bb1977c14d96eb8820222c9a8ac91). Where
"#11924" is slow to drop silent peers below, the latest version fixes that.

Twenty-six runs on 22-24 December 2026, each with 130 nodes and 6 seed nodes and 0.3 txs a second. Seventeen use the same
random seed. The other nine repeat the silent peer test with [three more seeds](#four-random-seeds). In 21 runs, 13 nodes
misbehave:

- **Stalling peers** announce txs but send an empty reply 22 to 27 s after each request.
- **Silent peers** announce txs and never answer.
- **Slow peers** are honest, but send each tx 7 to 8 s late.

Stalling and silent peers are not counted in the results. Slow peers are.

Twelve newer runs test silent peers [for 2 hours and with 1,000 nodes](#two-hours-and-1000-nodes).

In short:

- #11924 greatly cuts the number of txs that get stuck, with all three kinds of peer.
- #11924 has two side effects: silent peers are dropped far less often, and slow peers cause some double downloads.
- A [small patch](#proposed-patch-for-silent-peers) makes nodes drop silent peers again. This held with all four seeds, over
  2 hours of txs and with 1,000 nodes.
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

### Silent peers are dropped far less with #11924

![How requests held by silent peers ended](images/silent-peers-kept.png)

A node drops a peer that misses more than 70% of its requests, after at least five. Only a request that times out after 30 s
counts as missed. With #11924 another peer usually delivers first. `remove_request` then deletes the request to the silent
peer without counting it, so 83% of the requests held for over 5 s never count.

Silent peers were dropped 212 times on master, 28 times with #11924 and 68 times with both PRs. They stay connected and hold
up more txs, so the median time to 95% of nodes is worse than on master (7.0 s against 4.2 s), although far fewer txs take
over 10 s.

### Proposed patch for silent peers

The latest version of #11924 has its own version of this, so the patch is no longer needed.

[`count-silent-peers.patch`](count-silent-peers.patch) applies on top of #11924. It adds 36 lines to the request manager and
three unit tests. When a backup delivers a tx, the node remembers the oldest request that the first peer has not answered:

- no answer within 30 s counts as a missed request, as on master
- a late answer changes nothing, so slow honest peers are not punished

The backup after 5 s stays as it is. All 34 request manager tests pass with the patch. Without it, the new test for a silent
peer fails.

We then ran it in the same simulated network as before.

![How often nodes dropped a peer for not answering](images/patch-drops.png)

Silent peers are dropped again: 263 times instead of 28 with #11924, and 220 instead of 68 with both PRs. Slow peers, which
are honest, are never dropped.

![Requests stuck for over 5 seconds as the run goes on](images/patch-stalled.png)

With the patch, fewer requests get stuck: about as few as on master from the middle of the run on.

![How quickly nodes receive a tx, with and without the patch](images/patch-arrivals.png)

With silent peers and #11924, the median time to 95% of nodes falls from 7.0 to 4.2 s, about the same as master, and the txs
that take over 10 s fall from 5.9% to 1.5% (master: 34.9%). With both PRs they fall from 6.6 to 4.8 s and from 5.3% to none
([numbers](results/patch-comparison.csv)). With normal peers the patch shows no slowdown.

**Do not read too much into the slow peers panel.** The patch looks better there too, but it should change nothing for slow
peers. That gap is probably chance, and it shows how much two runs can differ.

### Four random seeds

![The same test in four different random networks](images/seeds.png)

A seed changes which nodes are silent and who connects to whom. Seed 1 is the one used above. In all four networks
([numbers](results/seed-comparison.csv)):

- #11924 dropped far fewer silent peers than master: 7 to 40, against 109 to 293.
- With the patch, nodes dropped more silent peers than master: 130 to 369.
- The median time to 95% of nodes was longer with #11924 than on master: clearly in seeds 1 and 3, by only 0.2 s in seeds 2
  and 4. With the patch it was within 0.1 s of master.
- #11924 cut the txs that take over 10 s, with and without the patch.

The patch does not clearly change how many txs take over 10 s: fewer in seeds 1 and 2, the same in seed 4, more in seed 3. In
seed 3 a silent peer was the first to broadcast 15 txs with the patch and 3 without, and no version can fix those quickly.

### Two hours and 1,000 nodes

These runs start from a ready-made chain, so the txs start after 15 minutes instead of 5 hours. All have 10% silent peers.

![Shorter tests, a longer one and a bigger one](images/ready-chain.png)

In all four tests ([numbers](results/ready-chain-comparison.csv)):

- #11924 dropped fewer silent peers than master, and the patch brought that back. With 1,000 nodes: 1,639 on master, 218 with
  #11924 and 1,663 with the patch.
- The median time to 95% of nodes was longer with #11924 than on master, and close to master with the patch.
- #11924 cut the txs that take over 10 s from 23-26% to 1-9%, and to 2-6% with the patch. The patched version was clearly
  better than #11924 alone over 2 hours and with 1,000 nodes, and slightly worse in the two short tests.

The seed 1 and 1,000-node networks are different networks, although they share a seed number.

![How quickly nodes receive a tx](images/ready-chain-arrivals.png)

The 2 hour test also has a block about every 2 minutes. A node can then get a tx from the block instead, so this section
leaves out the half of the txs that had a block within 90 s. Every other tx reached every honest node, apart from four on
master: a block came 91 to 103 s after they started and brought them to the last nodes.

**When #11924 does drop silent peers.** It is not never: 414 times in 2 hours, against 993 on master.

![Silent peers dropped so far](images/drops-over-time.png)

With #11924 the drops come in jumps, mostly about 30 s after a tx that stalls right at the start: 88% of them, in a time
window that covers 24% of the run. Such a tx has a silent peer as its first public broadcaster. That peer announces the tx to
its neighbours and never sends it. Nobody else can deliver it, so every request runs into the 30 s timeout and counts. When a
backup does deliver, the request does not count.

**Txs that stall at the start.** They usually wait about 35 s (20 to 61 s) in every version, most likely until another node on
the private first part of the route (the Dandelion++ stem) broadcasts them too. We followed one on master: the stem led back to a silent node, which
broadcast the tx and sent it to nobody, and 103 s later a block brought it. How often this happens differs a lot between
runs, in no fixed order between the versions. Neither the PRs nor the patch are meant to prevent it.

### What the patch does not do

The patch does not help against stalling peers, because their empty reply still counts as an answer. It does not reduce
double downloads either.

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
| #11924 + patch, silent peers | 341 | 4.2 s | 8.1 s | 98.4% | 1.02 | 265 kB |
| Both PRs + patch, silent peers | 340 | 4.8 s | 7.9 s | 99.6% | 1.03 | 158 kB |
| #11924 + patch, slow peers | 340 | 6.8 s | 9.0 s | 99.0% | 1.09 | 266 kB |
| Master | 247 | 3.2 s | 4.5 s | 100% | 1.02 | 246 kB |
| #11924 | 247 | 3.2 s | 4.3 s | 100% | 1.02 | 247 kB |
| #11925 | 247 | 3.3 s | 4.2 s | 100% | 1.03 | 140 kB |
| Both PRs | 247 | 3.2 s | 4.5 s | 100% | 1.02 | 137 kB |
| #11924 + patch | 341 | 3.1 s | 3.9 s | 100% | 1.02 | 268 kB |

- With normal peers, every 95% interval for the change in the median from master to a PR includes zero
  ([numbers](results/median-t95-differences.csv)).
- Stalling peers were never dropped, in any run: their empty reply counts as an answer.

## Limits

- One load, and one random seed for everything except silent peers: these are early hints, not conclusions. The 2 hour and
  1,000-node tests are one run per version. The confidence intervals cover differences between txs, not between networks.
- Shadow does not charge processor time, so slow code or lock contention does not show.
- A bad peer was sometimes the first to broadcast a tx, which no version can fix quickly. This is chance, and it differs
  between runs: 41, 8 and 2 txs with stalling peers, and 0, 15 and 17 with silent peers (master, #11924, both PRs). Without
  those txs the medians are 24.5, 6.5 and 6.8 s with stalling peers, and 4.4, 7.0 and 6.6 s with silent peers. Both
  patch runs with silent peers had 5 such txs; without them the medians are 4.2 s (#11924) and 5.0 s (both PRs).
- The patch run with normal peers was longer than the other normal runs, so it has more txs.
- Not tested: churn, a much busier network, and more seeds for the other peers.

## Run it again

Use a fresh Ubuntu 22.04 VM that you can throw away, as root. The scripts change its kernel and settings. These runs
used 23 threads and 49 to 64 GB of memory. Setup takes about 45 minutes and each pair of runs 70 to 120.

```
./box1-kernel.sh                      # newer kernel for memory merging, then reboots
./box2-build.sh                       # monerosim and the monerod versions; ends with BUILD_OK
./box3-run.sh master-late p11924-late # two at a time; results in ~/results
```

Or run `./package/install.sh` instead of `box2-build.sh`. It downloads the
[files built on GitHub](https://github.com/plowsof/txrelay-v2-sim/pkgs/container/txrelay-v2-sim) in a few minutes, including
the ready-made chain described below, so you can skip `make-chain.py`.

`ONLY="v1 p11924 both late" ./box2-build.sh` builds just those versions. `v1` is always needed for the wallet.

For the runs that start from a ready-made chain (names ending in `-short`, `-2h`, `-1k` or `-privacy`), make the chain first:

```
apt-get install -y faketime
python3 make-chain.py ~/ready ~/.monerosim/bin/monerod-v1 ~/.monerosim/bin/monero-wallet-rpc-v1 --users 50 --each 60
MONEROSIM_READY_CHAIN=~/ready FROM_HOUR=0.2 SETTLE=60 ./box3-run.sh p11924-silent-1k p11924fix-silent-1k
```

With 92 threads and 98 GB of memory plus 60 GB of swap, the 2 hour test took 80 minutes (three runs at once) and two
1,000-node runs took 82 minutes. Those two needed about 130 GB together while the nodes started. `-1k` runs now turn off proof of
work and start nodes in groups: two at once then took 54 minutes on 61 threads and at most 15 GB.

`config.sh` writes the settings of a run from its name; the names are explained at its top. Runs without one of those
endings get a longer window than these runs had. The exact settings of each run are in
`results/runs/*/input_config.yaml`; the shorter runs used `SETTLE=120`. For the runs of 25 December, `config.sh` writes the same
file again.

To redraw the plots, run `Rscript plots.R`. `results/csv/` has one row per tx and honest node, and one per tx request;
`requests.py --csv` writes these files from the raw logs.

To test another version, add a `build` line in `daemons.sh` and its name in `gen.py`.

## Files

| | |
|---|---|
| `config.sh`, `gen.py` | write the settings of a run |
| `make-chain.py` | makes the ready-made chain, with coins for each wallet |
| `box1-kernel.sh`, `box2-build.sh`, `box3-run.sh` | prepare, build, run |
| `daemons.sh` | builds the monerod versions |
| `package/` | builds all of this on GitHub as a package; `install.sh` downloads it to a server |
| `analyze.py` | spread, copies and bytes |
| `requests.py` | how each tx request ended |
| `plots.R`, `images/` | the plots, made with R from `results/csv/` |
| `noise.py` | whether the difference between two runs is more than chance |
| `privacy.py` | how often spies name the right sender |
| `first-announced.py` | when each tx became public, and why |
| `source.py` | splits txs by an honest or bad first broadcaster |
| `withhold.patch` | makes the stalling (`late`) and silent peers (simulation only) |
| `slow.patch` | makes the slow peers (simulation only) |
| `count-silent-peers.patch` | proposed change to #11924, see above |
| `stem-log.patch` | logs the private phase of a tx, and makes the spies (simulation only) |
| `pr-9295.patch` | the changes of #9295, for master |
| `pr-9295-exponential.patch` | goes on top of it: embargo timers that are not rounded to whole seconds, and exponential fluff timers. Both were suggested for #9295 |
| `pr-9295-short-embargo.patch` | goes on top of both: embargo timers of at least 5 s plus 20 s on average. Our own idea, see [above](#a-shorter-embargo-timer) |
| `fake-pow.patch` | turns off proof of work (simulation only) |
| `instrument.patch` | adds request log lines (simulation only) |
| `monerosim-stop-mining.patch` | lets miners stop at a set time, or keep a fixed pace |
| `monerosim-ready-chain.patch` | starts every node from the ready-made chain |
| `results/` | numbers, settings and build checksums of each run |

The raw logs are about 3 GB and are not in the repo.

## Licence

BSD 3-Clause, like Monero and monerosim.

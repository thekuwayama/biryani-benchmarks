---
date: 2026-12-27
tags: [finding]
---

# Ruby 4.1.0 の CPU / wall time プロファイル（-c25 -m50）

> **2027-01-01 訂正**: このページの perf は `--call-graph dwarf` で取っていて、Ruby のスタックが途中で切れていた。inclusive の比率は過小で、4.1.0 の GC 全体は 28.8% ではなく約 58%、グローバル GC は 6.9% ではなく約 35% である。CPU 時間の合計は正しい。
> biryani v0.0.20 での値と、`--call-graph fp` で取り直した v0.0.18 の値 → [profile-biryani-0020](profile-biryani-0020.md)

Ruby 4.1.0 と biryani v0.0.18 で FlameGraph（perf）と rperf（wall）を取り直し、同じ biryani の 4.0.5 と比べた。
4.1.0 では futex が 20.9% から 3.9% に減り、代わりに GC（28.8%）とページフォルト（9.9%）が増えた。
GC の一部は、main Ractor が眠っているために終了した Ractor の objspace がたまることから来ている（[orphan-objspace-main-blocked](orphan-objspace-main-blocked.md)）。main Ractor を 10 ms ごとに起こすと、同じ 50,000 リクエストの CPU 時間は 10.96 s から 6.09 s に減る。
また、`thread_create_core` は SNT の補充ではなく、Ractor ごとのスタックの確保と初期化のコストだと分かった。

## 詳細

### 条件

- Lima VM（aarch64、4 CPU、8 GiB）、`h2load -n50000 -c25 -m50 -t10`、biryani v0.0.18、各条件 1 回。過去の計測（`-n10000`）よりリクエスト数が多い
- perf: `perf record -e cpu-clock -F 499 --call-graph dwarf -m 64M`。比率は ruby プロセス内の inclusive なので、行どうしは重なる
- 「main 起床」は、main Ractor が 10 ms ごとに起きる条件（`MAIN_WAKE=0.01`）。それ以外では h2load の終了まで main Ractor はブロックしたまま
- スクリプト: `load/server_c25_m50.rb`、`load/profile_rperf.rb`（どちらも `N` と `MAIN_WAKE` を環境変数で渡す）

### CPU（perf）

| | 4.0.5 | **4.1.0** | 4.1.0 main 起床 | 4.1.0 プール 8 |
|---|---|---|---|---|
| CPU 時間の合計（ruby プロセス） | 9.11 s | 10.96 s | **6.09 s** | 3.67 s |
| `vm_exec_core`（Ruby の実行） | 12.6% | 11.6% | 16.4% | **29.3%** |
| GC 全体（`gc_*` / `rb_gc*` / `objspace*`） | 13.6% | **28.8%** | 23.7% | 8.0% |
| うち sweep | 5.6% | 13.3% | 14.8% | 3.1% |
| うちグローバル GC（`gc_start_global`） | — | 6.9% | 0.3% | 0.1% |
| うち `objspace_absorb` | — | 0.3% | 0.4% | 0.0% |
| heap page の確保・解放 | 0.5% | 6.3% | 7.7% | 0.2% |
| page fault | 1.9% | 9.9% | 10.1% | 0.7% |
| mmap / munmap / madvise | 2.6% | 4.2% | 6.0% | 0.2% |
| futex | **20.9%** | 3.9% | 5.0% | 2.7% |
| malloc / free | 3.9% | 4.3% | 5.8% | 5.8% |
| `thread_create_core` | 2.0% | 0.9% | 1.1% | 0.0% |

- **futex は 4.1.0 でほぼ問題にならなくなった**。4.0.5 の futex のうち約 11 ポイントは mutex の unlock（`rb_native_mutex_unlock`）から来ていて、ロックの取り合いが多い。4.1.0 の同じ関数は 0.5%（main 起床で 5.4%）
- **4.1.0 で増えたのは、Ractor ごとのヒープを用意して返すコスト**（sweep、heap page、page fault、madvise）。main を起こしても残り、プール化するとほぼ消える
- master `17aeb89200` で 58.5% を占めた `objspace_absorb` は 0.3〜0.4% になった

### `thread_create_core` は SNT の補充ではなかった（Q5 の訂正）

これまで `thread_create_core` を「`IO#read` で SNT が dedicated になるたびに走る SNT の補充（`pthread_create`）」と説明してきたが、誤りだった。

| 50,000 リクエストあたり | 4.0.5 | 4.1.0 | 4.1.0 main 起床 |
|---|---|---|---|
| OS スレッドの生成（`clone3` の回数、bpftrace） | **20** | 497 | 985 |
| `clone3` の CPU 比率（perf） | 検出されず | 0.07% | 0.30% |
| `thread_create_core` の CPU 比率（perf） | 2.0% | 0.9% | 1.1% |

- `thread_create_core` の下にあるのは、VM スタックの初期化（`rb_ec_initialize_vm_stack`）でのページフォルトと、スタックの `mprotect`。どちらも Ractor を 1 つ作るたびに [`native_thread_create_shared`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched_mn.c#L1126-L1166) が行う処理である
- 根拠にしていた 4.0.2 の SVG（`flamegraph_c25_m50.svg`、`flamegraph_baseline.svg`）を見直しても、`thread_create_core` の下は `nt_alloc_stack` と `rb_ec_initialize_vm_stack` で、`clone` / `pthread_create` のフレームは 1 つもない
- 「~10%」という値も、親子関係にある `thread_create_core`（5.24%）と `native_thread_create`（5.24%）を足した二重計上だった。正しくは `-c25 -m50` で 5.2%、ベースラインで 7.1%
- 4.1.0 では OS スレッドの生成が 4.0.5 より多い。余った SNT を retire させて作り直すようになった（`43793ca21a`）ためと考えている（未確認）。ただし CPU は 0.3% 以下で、改善の余地は小さい

→ [contributions/snt-replenishment-overhead](../contributions/snt-replenishment-overhead.md) はクローズした。

### Wall time（rperf）

| メソッド（flat） | 4.0.5 | **4.1.0** | 4.1.0 main 起床 |
|---|---|---|---|
| `IO#read` | 48.0% | 47.7% | 48.6% |
| `Ractor::Port#receive` | 32.7% | 46.1% | 45.6% |
| `IO#write` | 14.8% | 2.9% | 2.8% |
| `Kernel#system` / `sleep`（main Ractor） | 2.2% | 2.5% | 2.3% |
| `Ractor.new` | 0.1% | 記録なし | 記録なし |
| 実行時間 | 5.35 s | 12.09 s | 4.03 s |

- `IO#read` と `Port#receive` は、recv_loop と select_loop がそれぞれ相手を待つ時間で、4.0.2 のときの `IO#read` 47.9% / `Ractor.select` 33.5% と同じ構造である（[ractor-select-wait-breakdown](ractor-select-wait-breakdown.md)）
- `IO#write` は 14.8% から 2.9% に減り、そのぶん `Port#receive` の待ちが増えた。4.0.5 の `IO#write` は 35.9 s 中 33.5 s が GVL 待ちでもブロックでもない時間として記録されている。減った理由は確かめていない
- **4.1.0 の rperf は、Ruby のコードを実行している時間をほとんど拾えていない**。タイマーによるサンプルは 4.0.5 が 5,324 回中 1,296 回、4.1.0 が 12,045 回中 8 回、main 起床でも 3,981 回中 374 回しか取れておらず、残りは GVL イベントの記録である。
  表の待ち時間は比べられるが、`Ractor.new` や HPACK など CPU を使うメソッドの比率は 4.1.0 では当てにならない。CPU は perf で見る
- 4.1.0 の rperf 計測時のスループットは 4,253 req/s で、プロファイラなし（約 6,900 req/s）より大きく落ちている。4.0.5（9,370）と main 起床（12,460）では落ち方が小さい

### 生データ

| 条件 | FlameGraph | rperf |
|---|---|---|
| 4.0.5 | `raw/flamegraphs/flamegraph_c25_m50_ruby405_biryani018.svg` | `raw/profiles/rperf_c25_m50_ruby405_biryani018_wall.json.gz` |
| 4.1.0 | `raw/flamegraphs/flamegraph_c25_m50_ruby410_biryani018.svg` | `raw/profiles/rperf_c25_m50_ruby410_biryani018_wall.json.gz` |
| 4.1.0 main 起床 | `raw/flamegraphs/flamegraph_c25_m50_ruby410_mainwake_biryani018.svg` | `raw/profiles/rperf_c25_m50_ruby410_mainwake_biryani018_wall.json.gz` |
| 4.1.0 プール 8 | `raw/flamegraphs/flamegraph_c25_m50_ruby410_biryani018_pool8.svg` | — |

## 関連ページ

- [orphan-objspace-main-blocked](orphan-objspace-main-blocked.md) — main Ractor が眠っていると objspace がたまる問題
- [scenarios/ruby-410-release](../scenarios/ruby-410-release.md) — 4.1.0 のスループットと RSS
- [scenarios/ruby-master-vs-405](../scenarios/ruby-master-vs-405.md) — 前回（master `17aeb89200`）の CPU 内訳
- [rperf-wall-vs-perf-cpu](rperf-wall-vs-perf-cpu.md) — 4.0.2 の wall time と、rperf / perf の使い分け
- [internals/ractor-mn-snt-lifecycle](../internals/ractor-mn-snt-lifecycle.md) — SNT のライフサイクル

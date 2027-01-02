# Wiki インデックス

**ゴール**: ruby/ruby の Ractor にパフォーマンス関連のコントリビュートをする。

最終更新: 2027-01-02（4.1 の `move: true` が遅くなった原因を確かめた）

---

## 特殊ページ

- [status](status.md) — 現時点の総合的理解とコントリビュート候補
- [log](log.md) — セッションの時系列記録
- [source-reading-guide](source-reading-guide.md) — ruby/ruby ソースコードの読み方ガイド（v4.1.0 `149c31e378` 基準）
- [contributions/README](contributions/README.md) — コントリビュート候補の一覧と判断基準

---

## シナリオ

- [scenarios/baseline-default](scenarios/baseline-default.md) — デフォルト（-c50 -m100）: 4,981 req/s、latency 866ms
- [scenarios/sweep-m-parameter](scenarios/sweep-m-parameter.md) — `-m` スイープ（1〜100）: ピーク m=50、6,183 req/s。レイテンシは m に線形比例
- [scenarios/sweep-c-parameter](scenarios/sweep-c-parameter.md) — `-c` スイープ（10〜100、m=50 固定）: ピーク c=25、7,695 req/s（全体最高）
- [scenarios/sweep-ruby-max-cpu](scenarios/sweep-ruby-max-cpu.md) — **RUBY_MAX_CPU スイープ（I/O バウンド）**: 全3回実施。Ruby 4.0.5 unset は 4.0.2 比 +4.3%（e98f95b4fd は 4.0.5 に未含なので PR の効果ではない）
- [scenarios/biryani-0020-yjit](scenarios/biryani-0020-yjit.md) — **biryani v0.0.20 + YJIT**: プール + YJIT で 109,245 req/s（全体最高。v0.0.19 の約 2.1 倍）、既定の構成で約 10,000 req/s。PR ごとの推移つき
- [scenarios/biryani-0019-yjit](scenarios/biryani-0019-yjit.md) — **biryani v0.0.19 + YJIT**: `stream_workers: 4` の定常状態で 52,423 req/s（YJIT なしは 41,355）。既定の構成では YJIT の差は約 3%。`-n10000` では立ち上がりの分だけ YJIT が遅く見える
- [scenarios/ruby-410-release](scenarios/ruby-410-release.md) — **Ruby 4.1.0 正式版**（biryani v0.0.18）: プールなし 10,992 req/s（4.0.5 比 +24%、preview1 の約 3.5 倍）、最大 RSS 約 190 MB。プール 4 で 21,249 req/s。ただし `-n50000` では 4.0.5 を下回る
- [scenarios/ruby-master-vs-405](scenarios/ruby-master-vs-405.md) — **Ruby 4.0.5 vs master 17aeb89200**（biryani 0.0.15）: master は約 3,400 req/s（4.0.5 の約 43%）、最大 RSS 2.2 GB（約 20 倍）
- [scenarios/stream-ractor-pool](scenarios/stream-ractor-pool.md) — **Stream Ractor のプール化**（シム）: 4.0.5 18,641 req/s（約 2.4 倍）、master 20,754 req/s（約 7 倍、4.0.5 を上回る）。最大 RSS 55 MB
- [scenarios/sweep-ruby-max-cpu-cpu-bound](scenarios/sweep-ruby-max-cpu-cpu-bound.md) — **RUBY_MAX_CPU スイープ（CPU バウンド）**: ピーク cpu=4、1,317 req/s。デフォルト8より+5.5%

---

## 発見・観察

- [findings/tcp-nodelay-delayed-ack](findings/tcp-nodelay-delayed-ack.md) — **biryani に `TCP_NODELAY` の設定がない**（v0.0.19 で解消）: Nagle アルゴリズムと遅延 ACK で、`-m1` は毎回約 40 ms 待つ。設定すると `-c25 -m1` は 563 → 6,143 req/s、`-m50` は +13%
- [findings/ractor-move-cost-41](findings/ractor-move-cost-41.md) — **4.1 の `move: true` は 4.0 の約 2〜4 倍の時間がかかる**。per-Ractor GC（PR #18194）で、ヒープの外を経由するようになったため。レビュー待ちの PR #18684 で、増えた時間の 11〜32% が減る
- [findings/profile-biryani-0020](findings/profile-biryani-0020.md) — **biryani v0.0.20 の CPU / wall time**: プールありでは `Port#send` / `Port#receive` が CPU の約 21%（YJIT ありで約 29%）。既定の構成は GC が約 61%。過去の perf（dwarf）は inclusive の比率が過小だった
- [findings/profile-ruby-410](findings/profile-ruby-410.md) — **4.1.0 の CPU / wall time**: futex 20.9% → 3.9%、GC 13.6% → 28.8%（dwarf での値で過小。4.1.0 は正しくは約 58%）。`thread_create_core` は SNT の補充ではなく、Ractor ごとのスタック確保だった（Q5 の訂正）
- [findings/orphan-objspace-main-blocked](findings/orphan-objspace-main-blocked.md) — **4.1.0 で main Ractor が眠っていると、終了した Ractor の objspace がたまり続ける**。`-n50000` で 6,922 req/s、main を起こすと 15,178 req/s
- [findings/latency-stream-multiplexing](findings/latency-stream-multiplexing.md) — 高レイテンシはストリーム多重化によるキューイング遅延が主因という仮説
- [findings/flamegraph-baseline-cpu-profile](findings/flamegraph-baseline-cpu-profile.md) — CPU: Ractor 生成 12%、futex 16%、GC 11%（ベースライン）
- [findings/flamegraph-c25-m50-vs-baseline](findings/flamegraph-c25-m50-vs-baseline.md) — -c25 -m50 で有効 CPU 仕事増（vm_exec_core 10%→14%）
- [findings/rperf-wall-vs-perf-cpu](findings/rperf-wall-vs-perf-cpu.md) — **大発見**: biryani は I/O バウンド。IO#read 47.9%、Ractor.new 0.0%
- [findings/futex-mn-scheduler-dedicated-nt](findings/futex-mn-scheduler-dedicated-nt.md) — futex ~11% の真因：ブロッキング I/O → dedicated SNT の cond_signal/wait
- [findings/ractor-select-wait-breakdown](findings/ractor-select-wait-breakdown.md) — **Q1 解答**: Ractor.select 33.5% はブロッキング I/O との並行待機（構造的必然）
- [findings/rperf-concurrent-vs-parallel](findings/rperf-concurrent-vs-parallel.md) — rperf の計測モデル：各 Ractor 独立の並行計測であり、実時間（並列）の重複を含む
- [findings/ractor-pool-feasibility](findings/ractor-pool-feasibility.md) — **Q3 解答**: Ractor プールは実装可能。当初は効果が限定的と予想したが、2026-10-11 の実測で 4.0.5 でも約 2.4 倍になり訂正
- [findings/per-ractor-gc-ractor-churn-cost](findings/per-ractor-gc-ractor-churn-cost.md) — **Q8**: master の per-Ractor GC では Ractor ごとに objspace 生成・retire GC・absorb が走る。`objspace_absorb` に O(N²) の末尾探索。4.1.0 正式版では大きく改善した（main Ractor が動いている場合）
- [findings/gc-cannot-create-page-after-major-gc](findings/gc-cannot-create-page-after-major-gc.md) — **Q10 解答**: 4.1.0-preview1 で biryani（`-c50 -m100`）が `[BUG] cannot create a new page after major GC` で落ちる。1 ページのヒープの唯一のページが pool に残ったまま、`heap_prepare` が頼る major GC がグローバル GC との重なりで minor GC になるのが原因。PR ruby/ruby#19734 がマージされ、4.1.0 で直った
- [findings/ractor-exit-free-page-leak](findings/ractor-exit-free-page-leak.md) — **Q9 解答**: 4.0.5 では終了した Ractor のページが `free_pages` に戻らず、10 個ごとに GC が走る。修正すると biryani は +62%（4.1.0 では起きない）
- [findings/ractor-io-copy-regression](findings/ractor-io-copy-regression.md) — 4.1（正式版を含む）では IO を Ractor にコピーで渡せない（4.0.x は `#clone` で動いた）。biryani 0.0.15 が動かない（main `cac9ff9` で move に変更済み）
- [findings/snt-keep-seconds-disabled](findings/snt-keep-seconds-disabled.md) — `SNT_KEEP_SECONDS = 0` により SNT プールが実行時に縮小しない（`e98f95b4fd` 時点。上流で削除済み、retire に置き換え）

---

## Ractor 内部実装

- [internals/ractor-overview](internals/ractor-overview.md) — Ractor 全体像（OS マッピング・ライフサイクル・共有モデル・API）
- [internals/biryani-ractor-architecture](internals/biryani-ractor-architecture.md) — biryani の Ractor 構造（接続 + recv_loop + ストリームごと生成）。v0.0.18 `0a94fcc` の IO move 渡し・lingering close・peer 切断時の Connection 終了・リクエスト完成時の Stream Ractor 生成
- [internals/ractor-port-implementation](internals/ractor-port-implementation.md) — Ractor::Port の C 実装（recv_queue 二段キュー）
- [internals/ractor-sync-wakeup](internals/ractor-sync-wakeup.md) — wakeup メカニズム精査（Win32 vs pthread 分岐・M:N スケジューラの実際のパス）
- [internals/ractor-mn-snt-lifecycle](internals/ractor-mn-snt-lifecycle.md) — SNT ライフサイクルと補充ロジック（`thread_create_core` との対応は 2026-12-27 に訂正）
- [internals/ractor-select-implementation](internals/ractor-select-implementation.md) — `Ractor.select` の C 実装（ポーリングループ・Linux/Win32 分岐・M:N スケジューラとの接続）
- [internals/mn-snt-pool-growth-shrink](internals/mn-snt-pool-growth-shrink.md) — `max_cpu`（成長上限）と `SNT_KEEP_SECONDS`（縮小速度）の役割と時系列シナリオ（`e98f95b4fd` 時点）
- [internals/ractor-local-gc-status](internals/ractor-local-gc-status.md) — Ractor-local GC の現状（Ruby 4.0.2）：ko1 RubyKaigi 2025 講演との対比、インフラは布石段階、本体は未実装（**古い**: master では per-Ractor GC が入った）
- [source-reading-guide](source-reading-guide.md) — ソースコード読み方ガイド（推奨読書順・関数・行番号）
- [internals/timer-waiting-list-sort](internals/timer-waiting-list-sort.md) — `timer_th.waiting` の O(n) ソート挿入 — biryani とは無関係（I/O はタイムアウトなし → O(1) パスを通る）。上流でタイマーホイール化され解決済み（`168eada435`）
- [internals/nonblocking-io-mn-scheduler-path](internals/nonblocking-io-mn-scheduler-path.md) — **Q2 解答**: biryani をノンブロッキング I/O 化すれば epoll ベースの M:N スケジューラ経路に乗り、dedicated SNT を回避できる（実測未実施）
- [internals/upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md) — `e98f95b4fd` → v4.1.0 の上流変更まとめ: スケジューラの `thread_sched.c` 化、SNT retire、タイマーホイール、`EPOLLONESHOT`、per-Ractor GC、preview1 → 4.1.0 の変更

---

## 未解決の疑問

- [questions/README](questions/README.md) — Q1〜Q10（Q1・Q2・Q3・Q4・Q5 解決済み。Q5 は 2026-12-27 に訂正。Q6: クローズ — SNT の生成は CPU の 0.3% 以下。Q7: 未着手 — biryani ノンブロッキング化の実測。Q8: 解決 — per-Ractor GC の Ractor ごとの固定コスト。4.1.0 で改善したが、main Ractor が眠っていると objspace がたまる。Q9: 解決 — 4.0.5 では終了した Ractor のページが空きリストに戻らず、GC とバリアが増える。Q10: 解決 — 4.1.0-preview1 の GC ページ確保の `rb_bug` は、グローバル GC との重なりで major GC が minor GC になるため。4.1.0 で修正済み）

---

## コントリビュート候補

- [contributions/default-max-cpu-cpu-count](contributions/default-max-cpu-cpu-count.md) — **★ マージ済み（e98f95b4fd）**: `default_max_cpu=8` → 物理 CPU 数に変更（I/O +3.1%・CPU +5.5%）
- [contributions/orphan-objspace-main-blocked](contributions/orphan-objspace-main-blocked.md) — **提出済み（issue、[Bug #22839](https://bugs.ruby-lang.org/issues/22839)）**: main Ractor がブロックしていると、終了した Ractor の objspace が吸収されずにたまり続ける（4.1.0 で再現、再現スクリプトあり。直し方 2 案を実験し、どちらも約 2.2 倍）
- [contributions/objspace-absorb-free-pages-tail](contributions/objspace-absorb-free-pages-tail.md) — **調査中**: `objspace_absorb` の free page 連結を O(N²) → O(src) に（コードは 4.1.0 にも残るが、遅さは再現しない。根拠の取り直しが必要）

### クローズ済み

- [contributions/snt-replenishment-overhead](contributions/snt-replenishment-overhead.md) — SNT 補充の `pthread_create` を削減 → 前提が誤り（SNT の生成は CPU の 0.3% 以下）
- [contributions/snt-keep-seconds-enable](contributions/snt-keep-seconds-enable.md) — SNT タイムアウト終了時の nt クリーンアップ修正 + SNT_KEEP_SECONDS 有効化 → 上流で実装済み（`dce74ebf04` / `43793ca21a`）
- [contributions/heap-prepare-pooled-page-global-gc](contributions/heap-prepare-pooled-page-global-gc.md) — `heap_prepare` の `rb_bug`（グローバル GC との重なり）→ 上流で修正済み（PR ruby/ruby#19734、`8bf6b129d3`、4.1.0）
- [contributions/ractor-io-copy-regression](contributions/ractor-io-copy-regression.md) — 4.1 で IO を Ractor にコピーで渡せなくなった → 上流の仕様（`db143863e8` のテストで固定）。`move: true` で渡す
- [contributions/ractor-cache-free-page-relink](contributions/ractor-cache-free-page-relink.md) — 終了した Ractor が借りていたページを `free_pages` に戻す → 提案しない（4.0 系の Ractor は実験的機能で、4.1 以降は該当のコードがない）
- [contributions/cond-signal-vs-broadcast](contributions/cond-signal-vs-broadcast.md) — ~~broadcast → signal~~（前提誤り：Linux では broadcast は走らない）

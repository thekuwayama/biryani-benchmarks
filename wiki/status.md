---
date: 2026-05-23
updated: 2027-01-01
tags: [status]
---

# Overview — Ractor パフォーマンスの総合的理解

**ゴール**: ruby/ruby の Ractor にパフォーマンスに関する改善 PR でコントリビュートする。

---

## アーキテクチャ

biryani は接続ごとに 2 Ractors（Connection + recv_loop）＋ストリームごとに 1 Ractor（Stream）を生成する。既定ではプールなし・使い捨て（v0.0.19 からは `stream_workers` / `max_connections` でプールにできる）。`-c25 -m50` で最大 1,300 Ractors。

```
h2load クライアント
    │ TCP/HTTP2
    ▼
Connection Ractor（接続ごと）
    ├─ recv_loop Ractor — IO#read でフレームを読み込み、共有ポート @port に [:frame, obj] を送信
    └─ select_loop — @port.receive でタグ（:frame / :response / :eof）ごとにディスパッチ
            ↓ リクエスト完成時
        Stream Ractor（ストリームごと）— proc.call → @port に [:response, res, stream_id] を送信
```

biryani v0.0.14 以降の構成（`raw/biryani` は v0.0.20。v0.0.15 以降に、IO を move で渡す変更、recv_loop の lingering close、peer が切断したら Connection を終える修正などが入り、v0.0.17 で Stream Ractor をリクエストの完成時に作るようになった）。v0.0.12 までは `Ractor.select(@sock, @streams_ctx.tx)` で 2 つのポートを待っていた。

詳細: [internals/biryani-ractor-architecture](internals/biryani-ractor-architecture.md)

---

## スループット特性

| 構成 | 同時 Ractors | req/s |
|------|------------|-------|
| -c50 -m100（デフォルト） | 5,100 | 4,981 |
| -c25 -m50（最適） | **1,300** | **7,695** |
| -c25 -m50 RUBY_MAX_CPU=4 | 1,300 | **8,456**（+10%） |
| -c25 -m50 Ruby 4.0.5 unset（=8 固定） | 1,300 | **7,464**（4.0.2 比 +4.3%、PR 未含） |
| -c25 -m50 Ruby 4.0.5 + biryani 0.0.15 unset | 1,300 | **8,238**（biryani 0.0.12 比 +10%） |
| -c25 -m50 **master `17aeb89200`** + biryani 0.0.15（IO move シム） | 1,300 | **約 3,400**（4.0.5 の約 43%、最大 RSS 2.2 GB） |
| -c25 -m50 4.0.5 + biryani 0.0.18 unset | 1,300 | 8,886（最大 RSS 約 70 MB） |
| -c25 -m50 **4.1.0** + biryani 0.0.18 unset | 1,300 | **10,992**（4.0.5 比 +24%、最大 RSS 約 190 MB。`-n50000` では 6,922 で、4.0.5 の 9,159 を下回る） |
| -c25 -m50 **4.1.0** + biryani 0.0.18 + main Ractor を 10 ms ごとに起こす | 1,300 | 13,719（`-n50000` では **15,178**） |
| -c25 -m50 **4.1.0** + biryani 0.0.18 + **Stream プール 4**（シム） | — | **21,249**（プールなしの約 1.9 倍） |
| -c25 -m50 4.0.5 + biryani 0.0.15 + **Stream プール 4**（シム） | — | **18,641**（プールなしの約 2.4 倍） |
| -c25 -m50 **master** + biryani 0.0.15 + **Stream プール 4**（シム） | — | **20,754**（プールなしの約 7 倍、4.0.5 を上回る。最大 RSS 55 MB） |
| -c25 -m50 4.1.0 + biryani **0.0.19**、`stream_workers: 4`（定常状態） | — | 41,355 |
| 同 + **YJIT** | — | 52,423 |
| -c25 -m50 4.1.0 + biryani **0.0.20**、`stream_workers: 4, max_connections: 32`（定常状態） | — | 79,392 |
| 同 + **YJIT** | — | **109,245**（最高） |

**2027-01-01: biryani v0.0.20**: v0.0.19 の後の PR（#91〜#95、#101、#104、#106 など）で、プールありは YJIT なしで約 1.9 倍、YJIT ありで約 2.1 倍になった。既定の構成も、文字列リテラルの凍結（#107、#106）で大きく伸び、main Ractor が眠ったままでも約 10,000 req/s（v0.0.19 の約 1.6 倍）になった。main を起こす場合の差は 5〜9%。#108〜#110 ではスループットは変わらない → [scenarios/biryani-0020-yjit](scenarios/biryani-0020-yjit.md)

**2026-12-31: biryani v0.0.19 と YJIT**: `TCP_NODELAY` が設定され、プールが組み込みになった。上の表のシムの値（約 21,000）は、遅延 ACK で頭打ちになっていた値である。
YJIT はプールありで約 27% 速くなるが、既定の構成では約 3% しか変わらない。`-n10000` の計測は YJIT の立ち上がりを含むので、YJIT の評価には使えない → [scenarios/biryani-0019-yjit](scenarios/biryani-0019-yjit.md)

4コア環境での最適 Ractor 数は 1,000〜1,500 程度。オーバーサブスクリプションで急落する。

**master `17aeb89200` では、biryani 0.0.15 はそのままでは動かない**: IO を Ractor にコピーで渡せなくなったため（`d549b394dc`）、1 リクエストも処理できない。
**IO を move で渡すシムで動かすと、4.0.5 の約 43% に落ちる**（4.1.0 正式版では改善。下記）: per-Ractor GC で Ractor 1 つごとに objspace の生成・retire GC・absorb が走り、Ractor を使い捨てる biryani はリクエストごとにそのコストを払う。
**Stream Ractor をプール化すると逆転する**: master 20,754 req/s、4.0.5 18,641 req/s。4.0.5 でも約 2.4 倍になるので、Ractor の使い捨てそのものがどちらの Ruby でも主要なコストだった → [scenarios/stream-ractor-pool](scenarios/stream-ractor-pool.md)
→ [scenarios/ruby-master-vs-405](scenarios/ruby-master-vs-405.md)、[findings/per-ractor-gc-ractor-churn-cost](findings/per-ractor-gc-ractor-churn-cost.md)、[findings/ractor-io-copy-regression](findings/ractor-io-copy-regression.md)

**2026-12-27: Ruby 4.1.0 正式版 + biryani v0.0.18 に移行**: `.ruby-version` は 4.1.0（`149c31e378`、2026-12-25）。
4.1.0 では、`-n10000` なら**プールなしでも 4.0.5 を約 24% 上回り**（10,992 vs 8,886 req/s）、最大 RSS は約 190 MB になった。
**ただし、リクエスト数を増やすと遅くなり、メモリも増え続ける**（80,000 件で 5,624 req/s、1 GB。4.0.5 は 9,738 req/s、91 MB）。main Ractor が眠っていて、終了した Ractor の objspace が吸収されないため → [findings/orphan-objspace-main-blocked](findings/orphan-objspace-main-blocked.md)。
preview1 で出ていた 3 つの問題のうち 2 つは解消した → [scenarios/ruby-410-release](scenarios/ruby-410-release.md)

| preview1 での問題 | 4.1.0 |
|---|---|
| Ractor の使い捨てが高くつく（約 3,100 req/s、RSS 2.1 GB、run を重ねると OOM） | **大きく改善したが、main Ractor が眠っていると残る**（上記）。`-n10000` で 10,992 req/s、約 190 MB。`bench_c` / `bench_m` の最大 RSS も 2.3〜2.4 GB → 0.33〜0.38 GB |
| `[BUG] cannot create a new page after major GC` で落ちる（Q10） | **解消**。PR ruby/ruby#19734（`8bf6b129d3`）が入り、`rake load` 30 回で 0 回 → [findings/gc-cannot-create-page-after-major-gc](findings/gc-cannot-create-page-after-major-gc.md) |
| IO を Ractor にコピーで渡せない（NEWS に記載なし） | **変わらない**。biryani は `cac9ff9` から move で渡しているので影響なし |

Stream Ractor のプール化は 4.1.0 でも約 1.9 倍（21,249 req/s）になる。Lima VM のメモリは、preview1 の OOM 対策で 8 GiB に増やしたまま（2026-11-03。それより前の計測は 4 GB）。

---

## Wall time の内訳（rperf、-c25 -m50）

Ruby 4.1.0 + biryani v0.0.20（flat。既定は `-n50000`、プールは `-n200000`）:

| メソッド | 既定 | プール 4 |
|---|---|---|
| `IO#read`（recv_loop がソケットを待つ） | 48.4% | 44.8% |
| `Ractor::Port#receive`（select_loop などが次のイベントを待つ） | 47.1% | 47.0% |
| `IO#write`（レスポンスの書き込み） | 1.6% | 6.0% |

**待ち時間の大半は I/O とメッセージ待ち**で、この構造は 4.0.2 + biryani 0.0.12 のとき（`IO#read` 47.9%、`Ractor.select` 33.5%、`IO#write` 14.6%）から変わっていない。
`Port#receive` の待ちは、`IO#read` がブロックしている間に select_loop も並行して待つ **構造的必然**である。2 つの Ractor の wall time が同じ実時間を別々に数えるので、
rperf の数値は加算できない（[findings/rperf-concurrent-vs-parallel](findings/rperf-concurrent-vs-parallel.md)）。
4.1.0 の rperf は、CPU を使っているメソッドのサンプルをほとんど取れない。CPU の内訳は perf で見る。

詳細: [findings/profile-biryani-0020](findings/profile-biryani-0020.md)、[findings/profile-ruby-410](findings/profile-ruby-410.md)（v0.0.18、4.0.5 との比較）、[findings/rperf-wall-vs-perf-cpu](findings/rperf-wall-vs-perf-cpu.md)（4.0.2）、
[findings/ractor-select-wait-breakdown](findings/ractor-select-wait-breakdown.md)

---

## CPU の内訳（perf、-c25 -m50）

Ruby 4.1.0 + biryani v0.0.20、`-F 499 --call-graph fp`、3 回の中央値、ruby プロセス内の inclusive（行どうしは重なる）。件数は、既定が `-n50000`、プールが `-n200000`:

| | 既定 | 既定、main 起床 | プール 4 | プール 4 + YJIT |
|---|---|---|---|---|
| CPU 時間の合計 | 7.21 s | 5.21 s | 8.05 s | 5.75 s |
| 1 リクエストあたり | 144 µs | 104 µs | 40 µs | 29 µs |
| GC 全体 | 61.2% | 49.9% | 2.9% | 3.7% |
| うちグローバル GC | 24.8% | 4.3% | 0.1% | 0.1% |
| `Ractor.new` | 13.4% | 11.6% | 0.0% | 0.0% |
| `Port#send` | 5.3% | 6.1% | **12.1%** | **16.8%** |
| `Port#receive` | 11.6% | 13.2% | **8.9%** | **12.1%** |
| `IO#write` | 2.2% | 3.4% | 12.9% | 16.1% |
| page fault | 12.2% | 16.0% | 0.2% | 0.3% |
| futex | 4.5% | 6.3% | 0.8% | 2.0% |

- **プールありでは、Ractor 間でメッセージを渡すコスト（`move: true` でのオブジェクトの分解と組み立て）が、CPU の約 21%（YJIT ありで約 29%）を占める** → [questions の Q11](questions/README.md)
- 既定の構成では、GC と Ractor の生成・終了が主なコストである
- **main Ractor が眠っていると、終了した Ractor の objspace がたまり、グローバル GC が重くなる** → [findings/orphan-objspace-main-blocked](findings/orphan-objspace-main-blocked.md)
- **2026-12-31 までの perf の比率は過小である**。`--call-graph dwarf` では Ruby のスタックが途中で切れていた（v0.0.18 の GC 全体は 28.8% ではなく約 58%）。4.0.5 や master の計測も同じ方式で、取り直していない
- `thread_create_core` は、Ractor ごとのスタックの確保と初期化のコストである。以前は「SNT の補充（`pthread_create`）で ~10%」と説明していたが、2026-12-27 に訂正した

詳細: [findings/profile-biryani-0020](findings/profile-biryani-0020.md)、[findings/profile-ruby-410](findings/profile-ruby-410.md)（v0.0.18、4.0.5 との比較）、[scenarios/ruby-master-vs-405](scenarios/ruby-master-vs-405.md)（master `17aeb89200`）、[findings/flamegraph-c25-m50-vs-baseline](findings/flamegraph-c25-m50-vs-baseline.md)（4.0.2）

---

## M:N スケジューラと SNT

Ruby 3.3+ の非 main Ractor は M:N スケジューラを使用。M Ruby スレッドを N OS スレッド（SNT）で処理。

- デフォルト SNT 上限: `default_max_cpu` = CPU 数（`sysconf(_SC_NPROCESSORS_ONLN)`、オンラインの論理 CPU 数）。e98f95b4fd（2026-06-06）でマージ済み。4.0.x（4.0.7 まで）には入っておらず、master のみ。変更前は固定値 8
- `IO#read` → dedicated SNT 取得 → `snt_cnt--` → `native_thread_check_and_create_shared` で補充
- ブロック中の Ractor は SNT を解放して休眠（M:N の恩恵）
- **上流 master（`17aeb89200`、2026-10-10。4.1.0-preview1 も同じ）での変化**: スケジューラは `thread_sched.c` / `thread_sched_mn.c` に移った。余った SNT は retire するようになり（`43793ca21a`、`SNT_KEEP_SECONDS` は削除）、タイムアウト付き待ちはタイマーホイール化され、I/O 待ちは `EPOLLONESHOT` 化された。per-Ractor GC も入った。4.1.0 では、タイマーからの SNT の補充に条件が付いた（`8bc77c0e18`）。biryani の 50,000 リクエストで作られる OS スレッドは 4.0.5 が 20、4.1.0 が 497〜985 で、CPU はどちらも 0.3% 以下 → [internals/upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md)

詳細: [internals/ractor-mn-snt-lifecycle](internals/ractor-mn-snt-lifecycle.md)

---

## rperf vs perf — ツールの使い分け

| ツール | 視点 | 向いている問い |
|--------|------|--------------|
| rperf | 各 Ractor 独立の wall time | 各 Ractor が何をして時間を使っているか |
| perf + FlameGraph | OS レベルの実時間 CPU 使用 | システム全体のボトルネックはどこか |

rperf は並行計測（重複あり）なので複数 Ractor の数値を合算できない。

---

## 未解決の疑問（抜粋）

| Q | 内容 | 状態 |
|---|------|------|
| Q1 | Ractor.select 33.5% の内訳 | **解決**（IO#read との並行待機） |
| Q2 | IO#read のノンブロッキング化の可否 | **解決**（EAGAIN 時のみ epoll パス。実測は Q7） |
| Q3 | Ractor プールの効果 | **解決**（2026-10-11 の実測で、4.0.5 で約 2.4 倍・master で約 7 倍。以前の「限定的」という予想は外れた） |
| Q4 | pthread_cond_broadcast の最適化 | **クローズ**（Linux では走らない） |
| Q5 | FlameGraph の thread_create_core の解釈 | **解決**（2026-12-27 に訂正: SNT の補充ではなく、Ractor ごとのスタックの確保と初期化） |
| Q6 | dedicated SNT のコストを下げられるか | **クローズ**（SNT の生成は CPU の 0.3% 以下で、下げる必要がない） |
| Q7 | biryani ノンブロッキング化の実測 | 未着手 |
| Q8 | per-Ractor GC 下で、使い捨て Ractor の回収は STW を誘発するか | **解決**（STW より Ractor ごとの固定コストが問題だった。4.1.0 で改善したが、main Ractor が眠っていると objspace がたまる） |
| Q9 | 4.0.5 でも Ractor の使い捨てはなぜ重いのか | **解決**（終了した Ractor のページが空きリストに戻らず、GC とバリアが増える。修正で +62%。4.1.0 では起きない → [findings/ractor-exit-free-page-leak](findings/ractor-exit-free-page-leak.md)） |
| Q10 | 4.1.0-preview1 の `[BUG] cannot create a new page after major GC` の経路 | **解決**（グローバル GC と重なって major GC が minor GC になり、1 ページのヒープの唯一のページが pool に残る。4.1.0 で修正済み） |
| Q11 | `move: true` のメッセージ渡しのコストを減らせるか | **調査中**（プール + YJIT で CPU の約 29%）。4.1 の move は 4.0 の約 2〜4 倍の時間がかかる → [findings/ractor-move-cost-41](findings/ractor-move-cost-41.md) |

詳細: [questions/README](questions/README.md)

---

## コントリビュート候補

| 候補 | 状態 | 根拠 |
|------|------|------|
| `default_max_cpu` を物理 CPU 数に | **マージ済み（e98f95b4fd）** | RUBY_MAX_CPU=4 で +3%（I/O）・+5.5%（CPU）、ko1 の TODO コメント |
| **main Ractor がブロックしていると objspace がたまり続ける** | **提出済み（issue、[Bug #22839](https://bugs.ruby-lang.org/issues/22839)）** | biryani `-n50000` で 6,922 → 15,178 req/s（main を起こした場合）。biryani なしの再現スクリプトあり。直し方 2 案の実験でも約 15,900 req/s |
| 終了した Ractor が借りていたページを `free_pages` に戻す（4.0 系のみ） | **クローズ**（提案しない） | 4.0 系の Ractor は実験的機能で、4.1 以降は該当のコードがない |
| SNT 補充オーバーヘッド削減 | **クローズ**（前提が誤り） | `thread_create_core` は SNT の補充ではなかった。SNT の生成は CPU の 0.3% 以下 |
| SNT タイムアウト時の nt 解放 + `SNT_KEEP_SECONDS` 有効化 | **クローズ**（上流で実装済み: `dce74ebf04` / `43793ca21a`） | — |
| `objspace_absorb` の free page 連結を O(N²) → O(src) に | 調査中（根拠の取り直しが必要） | コードは 4.1.0 にも残るが、遅さは 4.1.0 では再現しない（逐次生成 20,000 個: 4.13 s → 1.38 s、join しない場合も線形） |
| 4.1 で IO を Ractor にコピーで渡せない | **クローズ**（上流の仕様） | `db143863e8` がコピー時の `Ractor::Error` をテストで固定。`move: true` で渡す |
| `heap_prepare` の `rb_bug`（グローバル GC と重なって major GC が minor GC になる） | **クローズ**（上流で修正済み: PR ruby/ruby#19734、`8bf6b129d3`） | 4.1.0 で `rake load` 30 回中 0 回 |
| broadcast → signal | **クローズ** | Linux では broadcast は走らない |

詳細: [contributions/](contributions/)

---

## 関連ページ

- [index](index.md) — 全ページカタログ
- [log](log.md) — セッションの時系列記録

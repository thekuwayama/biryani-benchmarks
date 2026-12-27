---
date: 2026-05-27
updated: 2026-12-27
tags: [internals]
---

# ruby/ruby Ractor ソースコード読み方ガイド

wiki で出てきたトピックに沿って、ソースコードをどの順で読めばよいかをまとめる。
`raw/ruby-src/` はタグ `v4.1.0`（commit `149c31e378`、2026-12-25）を指すサブモジュールなので、ここに書いた行番号でそのままジャンプできる。

> 2026-10-11 に `e98f95b4fd` → `17aeb89200` へ更新した。M:N スケジューラは `thread_pthread.c` / `thread_pthread_mn.c` から
> `thread_sched.c` / `thread_sched_mn.c` に移っている。変更点の一覧: [internals/upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md)
>
> 2026-11-03 に `17aeb89200` → `v4.1.0-preview1`（`2d08b5f42f`）へ更新した。間は 36 コミットで、Ractor・スケジューラ・GC 関連のファイル
> （`ractor*.c` / `ractor_core.h` / `thread*.c` / `thread_sched*.{c,h}` / `vm_core.h` / `gc.c` / `gc/default/default.c`）には差分がない。
> そのため行番号はそのままで、permalink のコミットだけを差し替えた。wiki 本文の「master `17aeb89200`」は、ソースについては preview1 と読み替えてよい。
>
> 2026-12-27 に `v4.1.0-preview1` → `v4.1.0`（`149c31e378`）へ更新した。間は 3,224 コミットで、`ractor.c`・`gc/default/default.c` をはじめ、Ractor・GC・スケジューラのファイルも変わっている。
> 行番号は `git diff` で新しい位置に対応づけ、中身が変わった関数は範囲を確認し直した。変更点: [internals/upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md) の「v4.1.0-preview1 → v4.1.0 の変更」

## 全体像

### レイヤー構成

Ruby API から OS まで 4 層に分かれる。

```mermaid
flowchart TD
    subgraph Ruby_API["Ruby API 層"]
        A["Ractor.new\nPort#send / Port#receive\nRactor.select"]
    end
    subgraph Ractor_impl["Ractor 実装層"]
        B["ractor.c\nライフサイクル管理"]
        C["ractor_sync.c\nメッセージ送受信・wakeup"]
    end
    subgraph MN["スケジューラ層（POSIX / Windows 共通）"]
        D["thread_sched.c\nSNT・GRQ 管理・retire"]
        E["thread_sched_mn.c\nSNT 補充・I/O 待機・タイマーホイール"]
    end
    subgraph PF["プラットフォーム層"]
        P["thread_pthread.c\nmutex/cond・pthread_create・epoll/kqueue"]
    end
    subgraph OS_layer["OS 層"]
        F["epoll / kqueue\npthread_create / futex"]
    end

    A -->|ractor_create| B
    A -->|"ractor_send_basket\nractor_selector__wait"| C
    C -->|"rb_ractor_sched_wakeup\nrb_ractor_sched_wait"| D
    D -->|"native_thread_create0\nrb_native_cond_*"| P
    E -->|"epoll_ctl / epoll_wait"| P
    P --> F
```

### ファイル依存関係

ヘッダの include（点線）と関数呼び出し（実線）の 2 種類がある。
`thread_sched.c` / `thread_pthread.c` / `thread_sched_mn.c` は、どれも単独ではコンパイルされない。
`thread.c` を起点に入れ子で include される（`thread.c` → `thread_sched.c` → `thread_pthread.c` → `thread_sched_mn.c`）。

```mermaid
flowchart LR
    VM["vm_core.h\n(rb_thread_t)"]
    RCH["ractor_core.h\n(rb_ractor_t)"]
    TSH["thread_sched.h\n(rb_thread_sched / rb_native_thread)"]
    RC["ractor.c"]
    RS["ractor_sync.c"]
    T["thread.c"]
    TS["thread_sched.c"]
    TP["thread_pthread.c"]
    TSMN["thread_sched_mn.c"]

    VM -. include .-> RC
    RCH -. include .-> RC
    RCH -. include .-> RS
    TSH -. include .-> TP
    T -. "#include (L290)" .-> TS
    TS -. "#include THREAD_IMPL_SRC (L116)" .-> TP
    TP -. "#include (L1245)" .-> TSMN
    RS -->|"rb_ractor_sched_wakeup\nrb_ractor_sched_wait"| TS
```

---

## 読む順番

```
1. ractor_core.h          ← 構造体の地図
2. ractor.c               ← Ractor のライフサイクル
3. ractor_sync.c          ← send/recv/wakeup の実装
4. thread_sched.c         ← スケジューラ本体（SNT 管理・GRQ・retire）
5. thread_sched_mn.c      ← SNT 補充・I/O 待機・タイマーホイール
6. thread_pthread.c       ← pthread_create など OS との境界（必要なときだけ）
```

---

## ステップ 1：データ構造を把握する

まず「何があるか」を頭に入れる。実行の流れを追う前に構造体を眺めておく。

**[`ractor_core.h`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_core.h)**

| 構造体 | 内容 | wiki |
|--------|------|------|
| [`rb_ractor_t`（:103）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_core.h#L103) | Ractor 本体 | [ractor-overview](internals/ractor-overview.md) |
| [`rb_ractor_sync`（:33）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_core.h#L33) | 同期まわり・キュー・Port | [ractor-port-implementation](internals/ractor-port-implementation.md) |
| [`ractor_basket`（ractor_sync.c:214）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L214) | メッセージ 1 件 | [ractor-port-implementation](internals/ractor-port-implementation.md) |

**[`thread_sched.h`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.h)** — `rb_thread_sched` / `rb_native_thread` などスケジューラの構造体（`17aeb89200` で `thread_pthread.h` から分離）

[internals/ractor-overview](internals/ractor-overview.md) の「内部構造体」セクションに ASCII 図があるので、並べて読むと理解しやすい。

---

## ステップ 2：Ractor のライフサイクルを追う

**[`ractor.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c)**

| 読むべき関数 | 内容 | wiki |
|------------|------|------|
| [`ractor_status_set`（:187）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L187) | `created → running → blocking → terminated` の状態遷移 | [ractor-overview](internals/ractor-overview.md) |
| `ractor_create`（近辺） | `Ractor.new` の実装。スレッド生成への入り口 | [biryani-ractor-architecture](internals/biryani-ractor-architecture.md) |

ファイルが長いので、`ractor_status_set` を grep して前後を読めば十分。

---

## ステップ 3：メッセージ送受信と wakeup

**[`ractor_sync.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c)**

| 読むべき関数 | 内容 | wiki |
|------------|------|------|
| [`ractor_send_basket`（:1594）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L1594-L1628) | `Port#send` の実装。受信側のロックを持ったまま enqueue → `ractor_wakeup_all_locked` を呼ぶ | [ractor-port-implementation](internals/ractor-port-implementation.md) |
| [`ractor_wakeup_all_locked`（:1317）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L1317-L1342) | waiter を順に起こすループ（`4133daa130` でロックを取るラッパーと分離） | [ractor-sync-wakeup](internals/ractor-sync-wakeup.md) |
| [`ractor_selector__wait`（:1995）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L1995-L2013) | `Ractor.select` が全ポートをポーリングするループ。タイムアウト用の `end` を取る | [ractor-select-implementation](internals/ractor-select-implementation.md) |

[internals/ractor-sync-wakeup](internals/ractor-sync-wakeup.md) の「Linux の実際のコールチェーン」を手元に置いて読むと、どの行がどのステップか追いやすい（行番号は旧コミット時点）。

---

## ステップ 4：スケジューラの実装（核心）

**[`thread_sched.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c)**

| 読むべき箇所 | 内容 | wiki |
|------------|------|------|
| [`:985`（`thread_sched_to_waiting_common`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L985-L997) | ブロッキング操作の前に `native_thread_dedicated_inc` を呼ぶ | [nonblocking-io-mn-scheduler-path](internals/nonblocking-io-mn-scheduler-path.md) |
| [`:1305`（`ractor_sched_enq`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1305-L1343) | Ractor を GRQ に入れる | [ractor-mn-snt-lifecycle](internals/ractor-mn-snt-lifecycle.md) |
| [`:1351-1362`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1351-L1362) | `SNT_IDLE_RETIRE`・`SNT_KEEP_MINIMUM` の定義 | [upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md) |
| [`:1365`（`ractor_sched_deq`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1365-L1415) | SNT が GRQ から Ractor を取り出すループ。空振りが続いたときの retire 分岐もここ | [mn-snt-pool-growth-shrink](internals/mn-snt-pool-growth-shrink.md) |
| [`:1423`（`rb_ractor_sched_wait`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1423-L1493) | M:N スケジューラに入って眠る | [ractor-sync-wakeup](internals/ractor-sync-wakeup.md) |
| [`:1496`（`rb_ractor_sched_wakeup`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1496-L1524) | wakeup の実装（POSIX / Windows 共通） | [ractor-sync-wakeup](internals/ractor-sync-wakeup.md) |
| [`:1847`（`RUBY_MAX_CPU`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1847-L1857) | `max_cpu` の設定箇所 | [contributions/default-max-cpu-cpu-count](contributions/default-max-cpu-cpu-count.md) |
| [`:1867`（`native_thread_dedicated_inc`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1867-L1885) | dedicated 化で `snt_cnt` を減らす | [ractor-mn-snt-lifecycle](internals/ractor-mn-snt-lifecycle.md) |
| [`:1888`（`native_thread_dedicated_dec`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1888-L1917) | dedicated 解除。プールが満杯なら nt を retire させる | [nonblocking-io-mn-scheduler-path](internals/nonblocking-io-mn-scheduler-path.md) |
| [`:1985`（`nt_start`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L1985-L2034) / [`:2064`（`nt_shared_loop`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L2064-L2124) | SNT のメインループ。retire した nt は `native_thread_destroy_self` で自分を解放する | [contributions/snt-keep-seconds-enable](contributions/snt-keep-seconds-enable.md) |
| [`:2471`（`timer_thread_set_timeout`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched.c#L2471-L2521) | タイマースレッドの 10 ms の tick。GRQ にエントリが取り残されたときだけ SNT を補充する（`8bc77c0e18`） | [upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md) |

**[`thread_sched_mn.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched_mn.c)**

| 読むべき箇所 | 内容 | wiki |
|------------|------|------|
| [`:106`（`timer_wheel_insert`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched_mn.c#L106-L135) | タイムアウト付き待ちを入れる階層タイマーホイール（O(1)） | [timer-waiting-list-sort](internals/timer-waiting-list-sort.md) |
| [`:536`（`thread_sched_wait_events`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched_mn.c#L536-L614) | ノンブロッキング I/O が EAGAIN を返したときの epoll 待ちパス | [nonblocking-io-mn-scheduler-path](internals/nonblocking-io-mn-scheduler-path.md) |
| [`:930`（`native_thread_check_and_create_shared`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched_mn.c#L930-L987) | SNT 補充ロジック | [ractor-mn-snt-lifecycle](internals/ractor-mn-snt-lifecycle.md) |
| [`:946-948`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched_mn.c#L946-L948) | 補充条件（`snt_cnt < max_cpu`、CAS ループ） | [mn-snt-pool-growth-shrink](internals/mn-snt-pool-growth-shrink.md) |
| [`:1462`（`timer_thread_register_waiting`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_sched_mn.c#L1462-L1576) | I/O / タイムアウト待機の登録 | [timer-waiting-list-sort](internals/timer-waiting-list-sort.md) |

**[`thread_pthread.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_pthread.c)**（プラットフォーム層）

| 読むべき箇所 | 内容 | wiki |
|------------|------|------|
| [`:509`（`native_thread_destroy_self`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_pthread.c#L509-L517) | retire する SNT が自分の nt を解放する | [upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md) |
| [`:832`（`native_thread_create0`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_pthread.c#L832-L868) | `pthread_create`（FlameGraph の `thread_create_core`） | [ractor-mn-snt-lifecycle](internals/ractor-mn-snt-lifecycle.md) |
| [`:961`（`native_thread_default_max_cpu`）](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/thread_pthread.c#L961) | `sysconf(_SC_NPROCESSORS_ONLN)` による `max_cpu` のデフォルト値 | [contributions/default-max-cpu-cpu-count](contributions/default-max-cpu-cpu-count.md) |

---

## 実用的なコツ

- **grep を起点にする**: 関数名（`ractor_wakeup_all`, `native_thread_dedicated_inc` 等）で grep して前後 30 行を読む方が、ファイル全体を読むより速い
- **wiki の行番号**: このガイドと `149c31e378`（v4.1.0）の permalink は最新コミットの行番号である。冒頭に「`e98f95b4fd` 時点」と注記したページの `:行番号` は旧コミットのもので、`raw/ruby-src` とは一致しない。Q10 の 2 ページ（`gc-cannot-create-page-after-major-gc`・`heap-prepare-pooled-page-global-gc`）は preview1（`2d08b5f42f`）のまま残している
- **プラットフォームの切り替え**: `17aeb89200` ではスケジューラが共通化されたため、`#ifdef RUBY_THREAD_PTHREAD_H` で読み飛ばす場面は減った。プラットフォーム差分は `thread_pthread.c` / `thread_win32.c` にまとまっている

---

## 用語集

ソースを読むときに頻出する略語・概念の一覧。

| 用語 | 正式名称 / 説明 |
|------|----------------|
| **SNT** | Shared Native Thread。M:N スケジューラが複数の Ruby スレッドで共有する OS スレッド。`vm->ractor.sched.snt_cnt` で管理。 |
| **DNT** | Dedicated Native Thread。ブロッキング I/O（`IO#read` 等）の間、1 つの Ruby スレッドが専有する OS スレッド。`vm->ractor.sched.dnt_cnt` で管理（デバッグログ用）。 |
| **GRQ** | Global Ractor Queue。実行可能な Ractor を溜めるキュー。SNT が `ractor_sched_deq` でここから Ractor を取り出す。 |
| **M:N スケジューラ** | M 個の Ruby スレッドを N 個の OS スレッド（SNT）で処理する Ruby 3.3+ の実行モデル。非 main Ractor に適用。`RUBY_MN_THREADS=-1` で無効化、`=1` で main Ractor にも適用、`=2` で main スレッドにも適用。 |
| **`dedicated_inc` / `dedicated_dec`** | `native_thread_dedicated_inc` / `native_thread_dedicated_dec`。I/O ブロックの開始・終了時に SNT を dedicated にしたり戻したりし、`snt_cnt` を増減させる。戻るときにプールが満杯なら retire する。 |
| **`max_cpu`** | `vm->ractor.sched.max_cpu`。SNT プールの上限。`RUBY_MAX_CPU` 環境変数で指定する。デフォルトは論理 CPU 数（`e98f95b4fd` 以降）。 |
| **retire** | 余った SNT が自分で終了すること。GRQ の空振りが `SNT_IDLE_RETIRE`（3）回を超えたとき、または `dedicated_dec` の時点でプールが満杯のときに起きる（`43793ca21a`）。 |
| **`SNT_KEEP_MINIMUM`** | retire しても残す SNT の最小数（`MINIMUM_SNT > 1 ? MINIMUM_SNT : 1`）。最後の 1 本は残る。 |
| **`SNT_KEEP_SECONDS`** | （削除済み、`1da2eea37c`）旧コードにあったアイドル SNT のタイムアウト秒数。デフォルト 0 で無効だった。 |
| **`MINIMUM_SNT`** | SNT プールの最低維持数。現在 `0`（コメントには "for debug"）。 |
| **タイマーホイール** | タイムアウト付き待ちを管理する階層タイマーホイール（4 段 × 64 スロット）。旧 `timer_th.waiting` の O(n) ソート挿入を置き換えた（`168eada435`）。 |
| **`EPOLLONESHOT`** | M:N の I/O 待ちで、fd の epoll 登録を残したまま再アームする方式（`ce15950f56`）。 |
| **`readyq`** | per-NT の条件変数（`nt->readyq`）。`rb_ractor_sched_wakeup` などが `signal` を発行する。 |

---

## 関連ページ

- [internals/upstream-scheduler-changes-2026](internals/upstream-scheduler-changes-2026.md) — `e98f95b4fd` → v4.1.0 の上流変更まとめ
- [internals/ractor-overview](internals/ractor-overview.md) — Ractor 全体像・構造体の解説
- [internals/biryani-ractor-architecture](internals/biryani-ractor-architecture.md) — biryani の Ractor 設計（Connection / recv_loop / Stream）
- [internals/ractor-port-implementation](internals/ractor-port-implementation.md) — `Ractor::Port` の C 実装・recv_queue 二段キュー
- [internals/ractor-sync-wakeup](internals/ractor-sync-wakeup.md) — wakeup メカニズム
- [internals/ractor-select-implementation](internals/ractor-select-implementation.md) — `Ractor.select` の C 実装
- [internals/ractor-mn-snt-lifecycle](internals/ractor-mn-snt-lifecycle.md) — SNT ライフサイクルと補充ロジック
- [internals/mn-snt-pool-growth-shrink](internals/mn-snt-pool-growth-shrink.md) — `max_cpu` と SNT プールの縮小
- [internals/nonblocking-io-mn-scheduler-path](internals/nonblocking-io-mn-scheduler-path.md) — ノンブロッキング I/O と epoll パス
- [internals/ractor-local-gc-status](internals/ractor-local-gc-status.md) — Ractor-local GC（Ruby 4.0.2 時点。per-Ractor GC が入る前の記述）
- [internals/timer-waiting-list-sort](internals/timer-waiting-list-sort.md) — `timer_th.waiting` の O(n) ソート挿入 TODO（上流で解決済み）

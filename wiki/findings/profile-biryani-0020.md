---
date: 2027-01-01
tags: [finding]
---

# biryani v0.0.20 の CPU / wall time プロファイル（Ruby 4.1.0、-c25 -m50）

biryani v0.0.20 で perf と rperf を取り直した。プールありでは、GC と正規表現のコストが減り、**`Port#send` と `Port#receive` が CPU の約 21%（YJIT ありでは約 29%）** を占めるようになった。ほとんどは、メッセージを `move: true` で渡すときのオブジェクトの分解と組み立てである。
既定の構成（リクエストごとに Ractor を作る）では、今も GC が約 61% を占める。
また、これまでの perf の計測（`--call-graph dwarf`）は、Ruby のスタックが途中で切れていて、**inclusive の比率が過小だった**と分かった。v0.0.18 も `--call-graph fp` で取り直して比べている。

## 詳細

### 条件

- Lima VM（aarch64、4 CPU、8 GiB）、Ruby 4.1.0（`--enable-yjit` でビルドしたもの。「YJIT」以外は `--disable-yjit`）、`h2load -c25 -m50 -t10`
- 件数は、既定の構成が `-n50000`、プール（`stream_workers: 4`）が `-n200000`。ウォームアップなし
- perf: `perf record -e cpu-clock -F 499 --call-graph fp`。各 3 回、順番を交互に逆にして取り、値は中央値。比率は ruby プロセス内の inclusive なので、行どうしは重なる
- rperf: wall モード、各 1 回
- 「main 起床」は、main Ractor が 10 ms ごとに起きる条件（`MAIN_WAKE=0.01`）
- スクリプト: `load/server_c25_m50.rb`、`load/profile_rperf.rb`（`N`、`MAIN_WAKE`、`BIRYANI_STREAM_POOL` を環境変数で渡す）

### dwarf ではスタックが切れていた

Ruby は aarch64 では `-mbranch-protection=pac-ret` 付きでビルドされ、戻りアドレスに署名（PAC）が付く。`--call-graph dwarf` で取ったスタックには `56fc5b615b9b27` のような署名付きのアドレスが残り、そこから先をたどれていなかった。
`--call-graph fp` に変えると、98〜99.9% のサンプルがスレッドの根元（`co_start` など）までつながる。

| 4.1.0 + v0.0.18、既定の構成 | dwarf（[profile-ruby-410](profile-ruby-410.md)） | fp（今回） |
|---|---|---|
| `vm_exec_core` | 11.6% | 83.1% |
| GC 全体 | 28.8% | 57.9% |
| グローバル GC（`gc_start_global`） | 6.9% | 35.0% |
| CPU 時間の合計 | 10.96 s | 11.15 s |

- CPU 時間の合計は変わらない。末端に近い関数の比率（self や、カーネルの中だけで閉じる futex・ページフォルト）への影響は小さい。呼び出し元に近い関数ほど過小になる
- GC 全体は集計する関数も少し変えた（今回は `rb_gc_impl_malloc` などの割り当ての関数を含めない）ので、差のすべてがスタックの切れによるものではない
- 4.0.5 や master の過去の計測も dwarf なので、同じ影響を受けているはずである（取り直していない）

### CPU（perf、fp）

| | v0.0.18 既定 | v0.0.20 既定 | v0.0.18 main 起床 | v0.0.20 main 起床 | v0.0.19 プール 4 | v0.0.20 プール 4 | v0.0.20 プール 4 + YJIT |
|---|---|---|---|---|---|---|---|
| CPU 時間の合計 | 11.15 s | **7.21 s** | 5.77 s | **5.21 s** | 16.18 s | **8.05 s** | **5.75 s** |
| 1 リクエストあたり | 223 µs | 144 µs | 115 µs | 104 µs | 81 µs | 40 µs | 29 µs |
| GC 全体 | 57.9% | 61.2% | 33.3% | 49.9% | 5.2% | 2.9% | 3.7% |
| うちグローバル GC | 35.0% | 24.8% | 4.5% | 4.3% | 0.1% | 0.1% | 0.1% |
| `Ractor.new` | 9.5% | 13.4% | 10.0% | 11.6% | 0.0% | 0.0% | 0.0% |
| **`Port#send`** | 4.4% | 5.3% | 6.1% | 6.1% | 7.3% | **12.1%** | **16.8%** |
| **`Port#receive`** | 7.6% | 11.6% | 7.9% | 13.2% | 5.1% | **8.9%** | **12.1%** |
| `IO#write` | 1.1% | 2.2% | 2.0% | 3.4% | 13.9% | 12.9% | 16.1% |
| `IO#read` | 0.5% | 0.7% | 1.2% | 1.0% | 1.7% | 3.7% | 5.2% |
| 正規表現 | 9.7% | 0.9% | 5.8% | 1.1% | 10.8% | 2.9% | 3.6% |
| malloc / free | 8.1% | 9.7% | 7.4% | 8.2% | 6.7% | 7.4% | 10.9% |
| page fault | 8.4% | 12.2% | 10.0% | 16.0% | 0.2% | 0.2% | 0.3% |
| futex | 4.1% | 4.5% | 5.0% | 6.3% | 0.7% | 0.8% | 2.0% |

v0.0.18 にはプールがないので、プールは v0.0.19 と比べている。

- **プールの CPU 時間は、v0.0.19 の半分になった**（16.18 → 8.05 s）。時間で見ると、正規表現（1.74 → 0.23 s）、`IO#write`（2.24 → 1.04 s）、GC（0.84 → 0.23 s）が大きく減った。正規表現は `gsub` と `URI()` をやめた #91 と #94、`IO#write` は HEADERS と DATA を 1 回で書く #93 に対応する
- **既定の構成は、GC と Ractor の生成・終了が大半を占める構造のまま**である。main が眠っているとグローバル GC が約 1.8 s かかり、main を起こすと約 0.2 s になる（[orphan-objspace-main-blocked](orphan-objspace-main-blocked.md)）

### `Port#send` / `Port#receive` のコスト（プール 4）

| 1 リクエストあたり | YJIT なし | YJIT あり |
|---|---|---|
| `Port#send` | 4.8 µs | 4.9 µs |
| `Port#receive` | 3.6 µs | 3.5 µs |

C で書かれた処理なので、YJIT では減らない。Ruby のコードが速くなった分だけ、比率が上がる。
biryani は 1 リクエストで、フレーム（recv_loop → Connection）、リクエスト（Connection → ワーカー）、レスポンス（ワーカー → Connection）の 3 つを `move: true` で送るので、送信 1 回あたりは約 1.6 µs になる。

`Port#send` の約 95% は [`rb_ractor_courier_build_move`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3437-L3480) である。オブジェクトのグラフを 2 回たどる。

| 処理 | `Port#send` に占める割合 |
|---|---|
| [`courier_capture`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L2985)（オブジェクトを分解してヒープの外に写す） | 約 50% |
| [`move_preflight`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3239)（渡せないオブジェクトがないか、先に全体を調べる） | 約 20% |
| `rb_gc_impl_malloc`（上の 2 つと重なる） | 約 20% |

`Port#receive` は、[`rb_ractor_courier_materialize`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3495)（受け取った側でオブジェクトを作り直す）が約 56%、[`rb_ractor_courier_free`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3691) が約 30%。メッセージを待つ処理（`ractor_wait_receive`）は約 5% しかない。

- `move: true` でも、オブジェクトは作り直される。コストは、インスタンス変数やハッシュの要素の数で増えるはずである（確かめていない）
- 減らせるかどうかは [questions の Q11](../questions/README.md) に記録した

### 既定の構成が #107 と #106 で速くなった理由

[scenarios/biryani-0020-yjit](../scenarios/biryani-0020-yjit.md) で「文字列の割り当てが減って GC のコストが下がったため」と推測していたことを確かめた。#105（`69a6f3b`）と #106（`2ccaca8`）を交互に 3 回ずつ測った。

| 50,000 リクエストの CPU 時間 | #105 | #106 | 差 |
|---|---|---|---|
| 合計 | 7.95 s（7.39〜8.23） | 7.15 s（6.99〜7.35） | -0.80 s |
| GC 全体 | 5.22 s（4.59〜5.52） | 4.38 s（4.30〜4.52） | -0.84 s |
| うちグローバル GC | 2.73 s（2.21〜2.92） | 1.80 s（1.78〜1.83） | -0.93 s |

**減ったのは GC で、そのほとんどがグローバル GC だった。** 推測は正しかった。main が眠っているとグローバル GC が重いので、main が眠っているときだけ大きく速くなったことも説明できる。
グローバル GC の回数が減ったのか、1 回が軽くなったのかは分けていない。

### Wall time（rperf）

| メソッド（flat） | v0.0.18 既定 | v0.0.20 既定 | v0.0.18 main 起床 | v0.0.20 main 起床 | v0.0.20 プール 4 |
|---|---|---|---|---|---|
| `IO#read` | 47.7% | 48.4% | 48.6% | 48.7% | 44.8% |
| `Ractor::Port#receive` | 46.1% | 47.1% | 45.6% | 47.2% | 47.0% |
| `IO#write` | 2.9% | 1.6% | 2.8% | 1.7% | 6.0% |
| `Kernel#system` / `sleep`（main Ractor） | 2.5% | 2.4% | 2.3% | 2.2% | 2.1% |
| 実行時間 | 12.09 s | 9.96 s | 4.03 s | 3.97 s | 2.83 s |

- 待ち時間の構造は v0.0.18 と同じである。`IO#read` と `Port#receive` は、recv_loop と select_loop がそれぞれ相手を待つ時間
- 4.1.0 の rperf は CPU を使っているメソッドをほとんど拾えない（[profile-ruby-410](profile-ruby-410.md)）。CPU は perf で見る
- 既定の構成では、rperf を付けると 5,018 req/s まで落ちる（付けなければ約 10,000 req/s）

### 生データ

| 条件 | FlameGraph | rperf |
|---|---|---|
| v0.0.20 既定 | `raw/flamegraphs/flamegraph_c25_m50_ruby410_biryani020.svg` | `raw/profiles/rperf_c25_m50_ruby410_biryani020_wall.json.gz` |
| v0.0.20 main 起床 | `raw/flamegraphs/flamegraph_c25_m50_ruby410_mainwake_biryani020.svg` | `raw/profiles/rperf_c25_m50_ruby410_mainwake_biryani020_wall.json.gz` |
| v0.0.20 プール 4 | `raw/flamegraphs/flamegraph_c25_m50_ruby410_biryani020_pool4.svg` | `raw/profiles/rperf_c25_m50_ruby410_biryani020_pool4_wall.json.gz` |
| v0.0.20 プール 4 + YJIT | `raw/flamegraphs/flamegraph_c25_m50_ruby410_biryani020_pool4_yjit.svg` | — |
| v0.0.18 既定（fp で取り直し） | `raw/flamegraphs/flamegraph_c25_m50_ruby410_biryani018_fp.svg` | — |
| v0.0.18 main 起床（fp で取り直し） | `raw/flamegraphs/flamegraph_c25_m50_ruby410_mainwake_biryani018_fp.svg` | — |

FlameGraph は 3 回のうち 2 回目のもの。

## 関連ページ

- [profile-ruby-410](profile-ruby-410.md) — 前回（v0.0.18、4.0.5 との比較）
- [orphan-objspace-main-blocked](orphan-objspace-main-blocked.md) — main Ractor が眠っていると objspace がたまる問題
- [scenarios/biryani-0020-yjit](../scenarios/biryani-0020-yjit.md) — v0.0.20 のスループット
- [internals/biryani-ractor-architecture](../internals/biryani-ractor-architecture.md)

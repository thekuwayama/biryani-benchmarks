---
date: 2026-12-27
tags: [scenario]
---

# Ruby 4.1.0 正式版 vs 4.1.0-preview1 vs 4.0.5（biryani v0.0.18、-c25 -m50）

Ruby 4.1.0（`149c31e378`、2026-12-25）と biryani v0.0.18（`0a94fcc`）で計測した。プールなしのスループットは **10,992 req/s** で、preview1（3,123 req/s）の約 3.5 倍になり、**4.0.5（8,886 req/s）も約 24% 上回った**。
最大 RSS は preview1 の 2.1 GB から約 190 MB に下がった。preview1 で見えていた「Ractor の使い捨てが高くつく」問題は、4.1.0 で大きく改善している。
Stream Ractor をプール化した場合は 4.1.0 でも約 21,200 req/s で、プールなしの約 1.9 倍になる。

> **2026-12-27 追記**: 上の結果は `-n10000` の場合に限る。リクエスト数を増やすと、プールなしの 4.1.0 は遅くなり、RSS も増え続ける（下の「リクエスト数を増やした場合」）。

> **2026-12-31 追記**: このページのプールありの値は、biryani に `TCP_NODELAY` がなく、遅延 ACK の約 40 ms で頭打ちになっていた。v0.0.19 では、同じ `-n10000` で 37,696 req/s になる → [biryani-0019-yjit](biryani-0019-yjit.md)

## 詳細

### 条件

- Lima VM（aarch64、4 CPU、8 GiB）、`h2load -n10000 -c25 -m50 -t10`、`RUBY_MAX_CPU` は未設定
- biryani はどの Ruby でも v0.0.18。プールは `load/ractor_pool_shim.rb`（`BIRYANI_STREAM_POOL=4`）
- 4.1.0 は ruby-build でビルド（configure は 4.0.5 と同じ: `--enable-shared --with-ext=openssl,psych,+ --disable-install-doc`、`-O3 -ggdb3`）
- スクリプト: `load/bench_compare_rubies.rb`（`CPUS=unset REPEAT=3`、毎回サーバーを起動し直す）、最大 RSS は `/usr/bin/time -v` + `load/server_c25_m50.rb`（各 2 回）

### スループット（3 回平均、req/s、失敗 0）

| | 4.0.5 | 4.1.0-preview1 | **4.1.0** |
|---|---|---|---|
| プールなし | 8,886 | 3,123 | **10,992** |
| プール 4 | 17,232 | 21,296 | 21,249 |
| 平均レイテンシ（プールなし） | 116〜123 ms | 267〜307 ms | **91〜96 ms** |
| 最大 RSS（プールなし） | 68〜74 MB | 2,141〜2,142 MB | **186〜188 MB** |

<details><summary>各回の値</summary>

| Ruby | プール | run1 | run2 | run3 |
|---|---|---|---|---|
| 4.0.5 | なし | 8,690 | 8,858 | 9,112 |
| | 4 | 16,450 | 17,760 | 17,485 |
| 4.1.0-preview1 | なし | 2,827 | 3,199 | 3,343 |
| | 4 | 21,143 | 21,343 | 21,403 |
| 4.1.0 | なし | 11,056 | 10,731 | 11,191 |
| | 4 | 21,267 | 21,097 | 21,384 |

</details>

- 差が出るのはプールなしの場合だけで、プールありの preview1 と 4.1.0 は同じ速さである。改善したのは Ractor を作って捨てるときのコストだと分かる
- preview1 のプールなしの値は、biryani v0.0.16 のとき（3,470 req/s、最大 RSS 2.2 GB）とほぼ同じ。biryani の更新（Stream Ractor をリクエストの完成時に作る）は、この負荷ではスループットを変えていない

### リクエスト数を増やした場合（プールなし）

| | `-n10000` | `-n50000` | `-n80000`（1 回） | `-n80000` の最大 RSS |
|---|---|---|---|---|
| 4.0.5 | 8,615 | 9,159 | 9,738 | 91 MB |
| 4.1.0 | 11,106 | **6,922** | **5,624** | **1,005 MB** |
| 4.1.0、main Ractor を 10 ms ごとに起こす（`MAIN_WAKE=0.01`） | 13,719 | **15,178** | — | — |

（req/s。`-n10000` と `-n50000` は 3 回平均。上の表とは別に取り直した値）

main Ractor が眠っていると、終了した Stream Ractor の objspace が吸収されずにたまる。`-n10000` の値にも影響が出ていて、main を起こすと約 24% 速い
→ [findings/orphan-objspace-main-blocked](../findings/orphan-objspace-main-blocked.md)

### Ractor の初期ヒープの寄与（4.1.0、プールなし、各 2 回）

4.1.0 では、非 main Ractor の初期ヒープが 1 KB（実質 1 ページ）から 256 KB になった（`6790274e7b`）。`RUBY_GC_RACTOR_HEAP_INIT_BYTES` で変えて比べた。

| `RUBY_GC_RACTOR_HEAP_INIT_BYTES` | req/s | 最大 RSS |
|---|---|---|
| 1024（preview1 の既定値） | 9,194 / 9,585 | 177〜178 MB |
| 65536 | 9,167 / 10,015 | 179 MB |
| 既定（262144） | 10,479 / 11,503 | 186〜188 MB |
| 2621440（main Ractor と同じ） | **12,329 / 12,312** | 274〜281 MB |

- 初期ヒープを preview1 と同じ 1 KB に戻しても約 9,400 req/s 出る。preview1 からの改善の大部分は、初期ヒープ以外の変更による
- 候補は、retire GC が空のページをページプールに返すようにした `7a39a7a957` など（[internals/upstream-scheduler-changes-2026](../internals/upstream-scheduler-changes-2026.md) の「v4.1.0-preview1 → v4.1.0 の変更」）。どのコミットが効いたかは切り分けていない

### Ractor の使い捨てのマイクロベンチ

| | 4.0.5 | 4.1.0-preview1 | 4.1.0 |
|---|---|---|---|
| 20,000 個を逐次生成・`value` で回収 | 1.07 s | 4.13 s | **1.38 s** |
| 同、20,000 個目の RSS | 11 MB | 677 MB | **23 MB** |
| join せずに 5,000 / 10,000 / 20,000 個作って終了するまで | — | 0.70 / 2.32 / 5.43 s | **0.36 / 0.68 / 1.32 s** |

4.1.0 では、どちらも所要時間が Ractor 数に対してほぼ線形で、RSS も増え続けない（各 1 回の計測）。ただし、どちらも main Ractor が動いている場合の値である。

### 安定性

| | 結果（4.1.0） |
|---|---|
| `rake load`（`-n10000 -c50 -m100 -t10`） | 30 回とも 10,000 件成功。`[BUG] cannot create a new page after major GC` は 0 回（最後の回は 7,335 req/s） |
| `bench_c`（`-c10`〜`-c100`） | 全件成功。ピークは `-c50` の 12,268 req/s（`-c25` は 11,685）。最大 RSS 383 MB |
| `bench_m`（`-m1`〜`-m100`） | 全件成功。ピークは `-m25` の 12,673 req/s（`-m50` は 12,475）。最大 RSS 333 MB |

`bench_c` / `bench_m` は各条件 1 回だけの値なので、ピークの位置は目安である。`bench_c` の `-c1` / `-c5` は、`-t10` が `-c` より大きいので h2load が起動しない（以前から）。

## 関連ページ

- [findings/profile-ruby-410](../findings/profile-ruby-410.md) — 4.1.0 の CPU / wall time の内訳
- [findings/orphan-objspace-main-blocked](../findings/orphan-objspace-main-blocked.md) — リクエスト数を増やすと遅くなる原因
- [findings/per-ractor-gc-ractor-churn-cost](../findings/per-ractor-gc-ractor-churn-cost.md) — preview1 までの Ractor 使い捨てコストの分析
- [findings/gc-cannot-create-page-after-major-gc](../findings/gc-cannot-create-page-after-major-gc.md) — 4.1.0 で直ったクラッシュ
- [scenarios/ruby-master-vs-405](ruby-master-vs-405.md) — 前回の比較（master `17aeb89200`）
- [scenarios/stream-ractor-pool](stream-ractor-pool.md) — プール化の計測
- [internals/upstream-scheduler-changes-2026](../internals/upstream-scheduler-changes-2026.md) — 4.1.0 までの上流の変更

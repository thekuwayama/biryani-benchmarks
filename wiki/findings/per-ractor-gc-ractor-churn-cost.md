---
date: 2026-10-11
updated: 2026-12-27
tags: [finding]
---

# per-Ractor GC で Ractor の使い捨てが高くつく（master 17aeb89200）

> **2026-12-27 更新**: **Ruby 4.1.0 正式版では大きく改善した**。biryani（プールなし）は 10,992 req/s で 4.0.5（8,886 req/s）を上回り、最大 RSS は約 190 MB になった（preview1 は 3,123 req/s、2.1 GB）→ §5、[scenarios/ruby-410-release](../scenarios/ruby-410-release.md)。
> §1〜§4 の数値は master `17aeb89200` / 4.1.0-preview1 での計測。permalink は v4.1.0 での位置に直してある。

master の per-Ractor GC では、Ractor 1 つごとに次の処理が走る。

- objspace（専用ヒープ）の生成と、ヒープページ約 3 枚の確保
- 終了時の full GC（retire GC）
- その objspace を別の Ractor に統合する absorb

biryani はストリームごとに Ractor を使い捨てるので、これがリクエストごとのコストになる。
スループットは 4.0.5 の約 43% に落ち、最大 RSS は約 20 倍になった（[scenarios/ruby-master-vs-405](../scenarios/ruby-master-vs-405.md)）。
加えて、absorb の free page チェーン連結に **O(N²)** の箇所があり、終了時の後始末が数秒かかっていた。

## 詳細

### 1. Ractor ごとの固定コスト（uprobe で回数を計測）

`perf probe` で関数の呼び出し回数を数えた（master + absorb 修正、biryani `-c25 -m50 -n10000` の 1 回分）。

| 関数 | 回数 | Ractor あたり |
|---|---|---|
| [`rb_gc_impl_objspace_alloc`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L13598-L13608) | 10,055 | 1 |
| [`rb_gc_impl_objspace_retire_gc`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L8934-L8957) | 10,053 | 1 |
| [`objspace_absorb`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L10228-L10491) | 10,053 | 1 |
| `gc_start` | 10,200 | ≈ 1（ほぼすべて retire GC） |
| `heap_page_allocate_and_initialize` | 31,041 | ≈ 3 |
| `gc_sweep_page` | 407,699 | ≈ 40 |

10,000 リクエスト = 10,000 個の Stream Ractor（+ 接続ごとの Connection / recv_loop 各 25）。
retire GC は、終了するスレッドが自分の objspace に対して `GPR_FLAG_FULL_MARK | GPR_FLAG_IMMEDIATE_SWEEP` の GC を行うもの（[`ractor.c:776`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L776) の `rb_gc_objspace_postmortem_self` 経由）。
deferred zombie を片付けた場合は 2 回目の GC も走る。

absorb 修正後の FlameGraph で上位に来るのは、この処理の中身である。

- `gc_sweep_plane` 14.4%
- `page_pool_acquire` 8.2%
- `gc_sweep_register_free_slot` 6.6%
- libc（memset など）11.8%

Ractor 生成時の空ヒープの確保・初期化と、終了時の sweep がほとんどを占める。

### 2. `objspace_absorb` の O(N²)

absorb 前の master の FlameGraph では、`objspace_absorb` の self が ruby プロセスの 58.5% を占めた。
`perf annotate` で見ると、そのサンプルの 99.6% が [`gc/default/default.c:10334`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L10331-L10337) の 1 行に集中していた。

```c
/* Append the free-page chain to the tail. */
if (sheap->free_pages) {
    struct heap_page **tail = &dheap->free_pages;
    while (*tail) tail = &(*tail)->free_next;   // ← dst の free page 連結リストを毎回末尾まで辿る
    *tail = sheap->free_pages;
```

absorb のたびに、吸収する側（dst）の `free_pages` 連結リストを末尾まで辿っている。
absorb するたびに dst のリストは src の分だけ伸びるので、N 回の absorb で O(N²) になる。
命令レベルでは 93% が `free_next` のロード 1 命令（ポインタチェイスのキャッシュミス）だった。この行は `85e3df9eaa`（2026-08-01、per-Ractor GC 本体）で入った。

absorb は次の 3 か所で起きる（[`gc.c:4865-4968`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4865-L4968)）。

| 経路 | いつ | 吸収先 |
|------|------|-------|
| `rb_gc_objspace_absorb_into_current` | `Ractor#value` で join したとき | join した Ractor |
| `objspace_absorb_disowned_zombies` | join されないまま Ractor オブジェクトが回収されたとき（postponed job） | main Ractor |
| `rb_gc_objspace_absorb_all_zombies` | VM 終了時（[`ractor.c:1331`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L1331)） | main Ractor |

biryani は Stream Ractor を `value` しないので、2 番目と 3 番目の経路で main に集まる。

**修正の実験**: dst のリストではなく src の（短い）リストを辿り、src のチェーンを dst の先頭に付け替える形に変えた。
sweep が free page を足すときも先頭に付け足している（`page->free_next = heap->free_pages`）ので、順序を変えても正しさは保たれると考えている。

| 指標 | master | master + 修正 | 4.0.5 |
|------|-------|--------------|-------|
| Ractor 20,000 個の逐次生成・join（マイクロベンチ） | 4.09 s | **1.52 s** | 1.19 s |
| biryani: プロセス全体の wall time | 9.15 s | **3.81 s** | 1.52 s |
| biryani: h2load のスループット | 約 3,400 req/s | 約 3,400 req/s（変化なし） | 約 8,000 req/s |

修正後は、マイクロベンチの所要時間が Ractor 数に対して線形になった（1,000 個あたり 0.07〜0.08 s で一定）。
biryani ではリクエスト処理中の absorb は少なく、ほとんどが終了時に起きているので、スループットは変わらなかった。

### 3. 終了した Ractor のメモリがグローバル GC まで返らない

マイクロベンチで、Ractor を 1 つ作っては `value` で回収し、RSS を記録した。

```
             4.0.5                         master 17aeb89200
  2,000 個   rss=11MB  global_gc=203       rss=145MB  global_gc=0
  8,000 個   rss=11MB  global_gc=803       rss=543MB  global_gc=0
 10,000 個   rss=11MB  global_gc=1003      rss=587MB  global_gc=1
 20,000 個   rss=11MB  global_gc=2003      rss=673MB  global_gc=2
```

- master では、Ractor 1 つあたり約 66 KB が残る。グローバル GC が 8,000〜10,000 個目あたりで初めて走るまで、RSS は線形に増え続ける
- absorb 修正を入れても RSS は変わらない（別の問題）
- biryani（`-n10000`）では最大 RSS が 2.2 GB になり、perf のバッファ（512 MB）を足すと 4 GB の VM で OOM になった
- 仮説（未検証）: biryani では main Ractor が `system("h2load")` でブロックしているため、main で実行される disowned zombie 吸収の postponed job が h2load の終了まで進まない。その間、zombie の objspace が溜まり続ける
- **2026-11-03（4.1.0-preview1 + biryani main `7359e96`）**: `load/server_c25_m50.rb`（`-n10000`）の最大 RSS は 4.1.0-preview1 で 2.20 GB、master `17aeb89200` で 2.20 GB、4.0.5 で 96 MB だった（biryani の更新では変わらない）。
  1 プロセスで 10,000 リクエストの h2load を続けて流す `load/bench_c.rb` は、2 回目の run の途中で anon-rss 3.6 GB に達し、**3 回中 3 回とも OOM killer に kill された**。`load/bench_m.rb` も途中から失敗した。
  1 回目の run のメモリが返りきらないまま 2 回目に入っている。4.1 を既定にした今、サーバーを使い回すスクリプトは 4 GB の VM では使えない
- 同じ条件（`-c50 -m100`）で、OOM ではなく `[BUG] cannot create a new page after major GC` で落ちることもある → [findings/gc-cannot-create-page-after-major-gc](gc-cannot-create-page-after-major-gc.md)
- **run を重ねたときの RSS**: 1 プロセスで `h2load -n5000 -c25 -m50` を 8 回続けて流し、各 run の後の RSS を測った。各 run の後に 3 秒待っても RSS は下がらなかった

  ```
  run                                   1      2      3      4      5      6      7      8
  4.1.0-pre1 biryani 7359e96（11-03）    840  1,154  1,380  1,697  2,054  2,168  2,259  2,296 MB
  4.1.0-pre1 biryani c417f0f（11-04）    745  1,147  1,439  1,514  1,819  2,049  2,345  2,548 MB
  4.0.5      biryani 7359e96（11-03）     87     99    137    169    176    205    217    239 MB
  4.0.5      biryani c417f0f（11-04）     86    102    118    123    125    130    148    151 MB
  ```

  - 11-03 は VM 4 GB、11-04 は 8 GiB。biryani `7359e96` までは、peer が切断しても Connection Ractor が終わらなかった（[internals/biryani-ractor-architecture](../internals/biryani-ractor-architecture.md)）。
    `c417f0f` では、各 run の 3 秒後に生きている Ractor は 2 個（main とサーバー）だけで、Connection Ractor は残っていない
  - 11-03 の計測では増分が小さくなっていったので「頭打ちに向かう」と書いたが、11-04 の計測では 8 回目まで +200〜300 MB ずつ増え続けた。**8 回では頭打ちになるとは言えない**
  - 4.0.5 は、Connection Ractor が終わるようになって増え方が小さくなった（239 → 151 MB）。4.1.0-preview1 は Connection Ractor が終わっても増え続けるので、主な原因は Connection Ractor の取り残しではない

- **VM を 8 GiB にした後の `bench_c` / `bench_m`**（4.1.0-preview1。`bench_c` は 10,000 リクエストの run を 4 回、`bench_m` は 6 回）:

  | biryani | `bench_c` | `bench_m` |
  |---|---|---|
  | `7359e96` | 成功（最大 RSS 4.7 GB） | 3 回中 2 回成功（5.1 GB / 5.0 GB）、1 回は OOM で kill（7.5 GB） |
  | `c417f0f` | 成功（4.5 GB） | 3 回とも最後の `-m100`（同時 Ractor 約 5,100）の run で OOM で kill（7.5〜7.7 GB） |

  8 GiB でも `bench_m` は安定して通らない。biryani `c417f0f` のほうが kill されやすいが、回数が少なく、差があるとは言い切れない。
  （この表は、1 プロセスで全 run を流していたころのもの。2026-11-04 に `bench_c` / `bench_m` は run ごとにサーバーを起動し直す形にし、最大 RSS は 2.4 GB / 2.3 GB で全件成功するようになった）
  原因の候補: `c417f0f` では各 run の終わりに、多数のリクエストを処理した Connection Ractor が終了する。そのたびに大きな objspace の retire GC と absorb が走る（未検証）

### 4. プール化で回避できる

biryani の Stream Ractor をワーカーのプールに差し替えると（`load/ractor_pool_shim.rb`）、master での objspace 生成・retire GC・absorb の回数は 10,000 回強から約 60 回になった。
スループットは 2,959 → 20,754 req/s で 4.0.5（プールありで 18,641 req/s）を上回り、最大 RSS は 2.2 GB → 55 MB になった。
per-Ractor GC のコストは、Ractor を作っては捨てる使い方のときに表に出る（[scenarios/stream-ractor-pool](../scenarios/stream-ractor-pool.md)）。

### 5. 4.1.0 での改善（2026-12-27）

| | 4.0.5 | 4.1.0-preview1 | 4.1.0 |
|---|---|---|---|
| Ractor 20,000 個の逐次生成・`value` | 1.07 s | 4.13 s | **1.38 s** |
| 同、20,000 個目の RSS | 11 MB | 677 MB | **23 MB** |
| join せずに 20,000 個作って終了するまで | — | 5.43 s | **1.32 s** |
| biryani `-c25 -m50`（プールなし、3 回平均） | 8,886 req/s | 3,123 req/s | **10,992 req/s** |

- **§3 の RSS の増加はほぼなくなった**。`7a39a7a957`（2026-10-21）で、retire GC が空のページをページプールに返せるようになった。
  それまでは空のページも終了した Ractor の objspace に残り、最大 12 枚（768 KB）が吸収先についてきた、とコミットメッセージにある
- **§2 の O(N²) も計測では見えなくなった**。[`objspace_absorb` の末尾探索](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L10331-L10337)のコードは残っているが、join しない Ractor 5,000 / 10,000 / 20,000 個で 0.36 / 0.68 / 1.32 s と線形だった。
  空のページが吸収先に渡らなくなり、辿るリストが伸びなくなったためと考えている。FlameGraph でも `objspace_absorb` は 0.3〜0.4% しかない（[profile-ruby-410](profile-ruby-410.md)）
- 初期ヒープが 256 KB に増えたこと（`6790274e7b`）の寄与は一部で、preview1 と同じ 1 KB に戻しても約 9,400 req/s 出る
- Ractor ごとの objspace の生成・retire GC・absorb という構造は変わらない。プール化すると 4.1.0 でも約 1.9 倍（21,249 req/s）になる
- **main Ractor が眠っていると、§3 の RSS の増加は 4.1.0 でも起きる**。上の表のマイクロベンチは main が動いている場合の値で、biryani のように main が眠ったままだと objspace が吸収されずにたまる（50,000 リクエストで約 660 MB、スループットは 4.0.5 を下回る）
  → [orphan-objspace-main-blocked](orphan-objspace-main-blocked.md)

## 関連ページ

- [orphan-objspace-main-blocked](orphan-objspace-main-blocked.md) — main Ractor が眠っているときの滞留
- [scenarios/ruby-410-release](../scenarios/ruby-410-release.md) — 4.1.0 での計測
- [scenarios/stream-ractor-pool](../scenarios/stream-ractor-pool.md) — プール化で回避した計測

- [scenarios/ruby-master-vs-405](../scenarios/ruby-master-vs-405.md)
- [contributions/objspace-absorb-free-pages-tail](../contributions/objspace-absorb-free-pages-tail.md)
- [internals/upstream-scheduler-changes-2026](../internals/upstream-scheduler-changes-2026.md) — per-Ractor GC の概要
- [internals/ractor-local-gc-status](../internals/ractor-local-gc-status.md) — Ruby 4.0.2 時点の Ractor-local GC
- [findings/ractor-pool-feasibility](ractor-pool-feasibility.md) — Stream Ractor をプールすれば、このコストの大半を避けられる
- [questions/README](../questions/README.md) — Q8

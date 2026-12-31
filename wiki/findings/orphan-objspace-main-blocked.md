---
date: 2026-12-27
updated: 2026-12-28
tags: [finding]
---

# main Ractor が眠っていると、終了した Ractor の objspace がたまり続ける（4.1.0）

Ruby 4.1.0 では、`Ractor#value` で値を受け取られずに終わった Ractor の objspace を main Ractor が吸収する（`Ractor#join` は終了を待つだけで、吸収しない）。その依頼は main Ractor を起こさないので、main が `sleep` などでブロックしていると吸収が進まず、objspace がたまり続ける。
biryani（main は眠ったまま）では、リクエスト数に比例して RSS が増え、スループットが落ちる。80,000 リクエストでは RSS が 1 GB になり、スループットは 4.0.5 の約 58% まで下がった。
main Ractor を 10 ms ごとに起こすだけで、50,000 リクエストのスループットは 6,922 → 15,178 req/s（約 2.2 倍）になる。Q8 に「残る問い」として書いていた仮説を裏付ける結果である。
上流には [Bug #22839](https://bugs.ruby-lang.org/issues/22839) として報告した（2026-12-28）。

## 詳細

### 課題

main Ractor が待っている間、終了した Ractor の objspace（ヒープ）を片付ける出口が閉じている。

```mermaid
flowchart TB
    subgraph now["現状（4.1.0）"]
        direction LR
        A1["Ractor が終了"] --> B1["吸収待ちの objspace<br/>増え続ける: 49,612 個"]
        B1 -. "進まない" .-x C1["main Ractor が吸収<br/>join や sleep で待ったまま"]
        B1 --> D1["RSS が増え続ける<br/>128 → 590 MB"]
        B1 --> E1["Ractor の生成が遅くなる<br/>0.43 → 1.45 秒"]
    end
    subgraph goal["あるべき姿（直し方の実験での値）"]
        direction LR
        A2["Ractor が終了"] --> B2["吸収待ちの objspace<br/>たまらない"]
        B2 --> C2["main が待っていても<br/>吸収される"]
        C2 --> D2["RSS が頭打ちになる<br/>40 万個で 150 MB 前後"]
        C2 --> E2["生成の速さが変わらない<br/>約 0.3 秒"]
    end
    now ~~~ goal
```

現状の値は、最小再現で 10,000 個目と 50,000 個目を比べたもの。生成の時間は Ractor 10,000 個あたり。

### 証拠: 本当にたまっているのか

終了した Ractor の objspace は、VM の配列 `vm->gc.zombie_objspaces` に登録され、吸収されると外れる。この配列を、動いているプロセスに gdb でつないで数えた（2026-12-28、4.1.0）。

```mermaid
%%{init: {"themeVariables": {"xyChart": {"plotColorPalette": "#d62728, #1f77b4"}}}}%%
xychart-beta
    title "作った Ractor の数と、吸収待ちの objspace（孤児）の数"
    x-axis "作った Ractor の数" ["10,000", "20,000", "30,000", "40,000", "50,000"]
    y-axis "孤児の数" 0 --> 50000
    line [9527, 19718, 29909, 39421, 49612]
    line [0, 0, 0, 0, 0]
```

右上がりの赤い線が、main が待ったままの場合。0 に張り付いた青い線が、main を 10 ms ごとに起こした場合。

| 作った数 | 待ったまま: 孤児 | 待ったまま: 配列全体 | 起こす: 孤児 | 起こす: 配列全体 |
|---|---|---|---|---|
| 10,000 | 9,527 | 10,000 | **0** | 607 |
| 20,000 | 19,718 | 20,000 | **0** | 2,811 |
| 30,000 | 29,909 | 30,000 | **0** | 1,445 |
| 40,000 | 39,421 | 40,000 | **0** | 895 |
| 50,000 | **49,612** | **50,000** | **0** | 4,357 |

- **孤児**は `owner_slot == NULL` の要素。Ractor オブジェクトも GC で回収済みで、main の吸収を待っている。残りは、Ractor は終わったがオブジェクトが未回収のもので、まだ吸収の対象ではない
- 待ったままの場合、配列全体が作った数と同じ。**1 つも吸収されていない**
- 同じ時点で、main Ractor には吸収ジョブが保留中の印（`postponed_job_triggered_bits`）が立っていた。main のスタックは `ractor_join` → `rb_ractor_sched_wait` → `pthread_cond_wait` で、眠ったままだった

件数だけでは、減らない理由までは分からない。そこで bpftrace で、吸収の依頼とジョブの実行を記録した。

| | main は待ったまま | main 起床（10 ms ごと） |
|---|---|---|
| 吸収の依頼（`rb_gc_objspace_disown`） | 49,621 回（61〜4,896 ms） | 45,644 回（53〜1,784 ms） |
| 吸収ジョブ（`gc_orphan_merge_job`） | **1 回**（4,959 ms、`Ractor#join` が戻った後） | 16 回（62〜1,790 ms） |

依頼は出続けているのに、main が待っている間は一度も実行されていない。

#### 測り方

計測には、下の「biryani を使わない再現」と同じ形の最小版を使った（main は `Ractor#join` で待つ。起こす場合は、main Ractor の別スレッドが `sleep 0.01` を繰り返す）。
gdb のときだけ、10,000 個ごとに 1.5 秒の停止を入れた。

```bash
# 件数だけなら 1 行で読める
sudo gdb -p <PID> -batch -ex 'p ruby_current_vm_ptr->gc.zombie_objspaces_count'

# 孤児の数と、main にジョブが保留されているか
cat > count.gdb <<'G'
set $vm = ruby_current_vm_ptr
set $n = $vm->gc.zombie_objspaces_count
set $orphan = 0
set $i = 0
while $i < $n
  if $vm->gc.zombie_objspaces[$i].owner_slot == 0
    set $orphan = $orphan + 1
  end
  set $i = $i + 1
end
printf "all=%lu orphan=%lu pending=%d\n", $n, $orphan, ($vm->ractor.main_ractor->postponed_job_triggered_bits >> $vm->gc.orphan_merge_pjob) & 1
G
sudo gdb -p <PID> -batch -x count.gdb

# 依頼の回数と、ジョブが走った時刻
sudo bpftrace -e '
  BEGIN { @t0 = nsecs; }
  uprobe:<libruby.so のパス>:rb_gc_objspace_disown { @disown = count(); }
  uprobe:<libruby.so のパス>:gc_orphan_merge_job { printf("%d ms\n", (nsecs - @t0) / 1000000); }
' -c '<ruby のパス> <スクリプト>'
```

Ractor の中の `$stdout` は main のものとは別なので、出力をファイルに流すときは Ractor の中で `$stdout.sync = true` にする。

### 原因

```mermaid
sequenceDiagram
    participant S as 終了した Ractor
    participant G as GC を走らせた Ractor
    participant M as main Ractor（sleep 中）
    S->>S: 終了。objspace を zombie_objspaces に登録
    G->>G: Ractor オブジェクトを回収（ractor_free → rb_gc_objspace_disown）
    G->>M: 吸収ジョブの bit と割り込みフラグを立てる（起こさない）
    Note over M: 眠ったままなのでジョブは走らない
    Note over G: zombie_objspaces が伸び続ける
```

1. Ractor オブジェクトが回収されると、[`rb_gc_objspace_disown`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4706-L4733) が main Ractor に吸収ジョブ（[`objspace_absorb_disowned_zombies`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4886-L4908)）を依頼する
2. 依頼に使う [`rb_postponed_job_trigger_for_ractor`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/vm_trace.c#L1968-L1986) は、割り込みフラグを立てるだけで相手を起こさない。コメントにも「Delivery is lazy: the target is not unblocked」とある
3. main がブロックから戻らない限りジョブは走らない。吸収ジョブは main でしか走らないので、ほかの Ractor が代わりに片付けることもない

[Feature #22227](https://bugs.ruby-lang.org/issues/22227) の設計の説明にも、join されずに（`value` を呼ばれずに）回収された Ractor の objspace は「main の次の safepoint で」main に統合すると書かれている（回収に気づくのが sweep の途中なので、postponed job にしている）。
main が長く safepoint に来ない場合については触れていない（§2.5）。

### CPU への影響

たまった objspace は、メモリだけでなく CPU も使う（FlameGraph、50,000 リクエスト、[profile-ruby-410](profile-ruby-410.md)）:

| | main は眠ったまま | main 起床 | 理由 |
|---|---|---|---|
| `gc_start_global` | 0.76 s | 0.02 s | グローバル GC は全 objspace を順に処理する。たまるほど 1 回が重くなる |
| `rb_gc_objspace_disown` | 0.43 s | 0.02 s | `zombie_objspaces` を先頭から線形に探す（1 回 O(N)） |
| `clock_gettime` | 1.03 s | 0.11 s | 約 9 割は、グローバル GC が objspace ごとに sweep の時間を測る処理（[`gc_sweeping_cpu_enter`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L9629)、[`gc_sweeping_exit`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L9660)）。2027-01-01 に `--call-graph fp` で確認 |
| CPU 時間の合計 | 10.96 s | 6.09 s | |

`gc_start_global` の 0.76 s は、スタックが途中で切れていたための過小な値である。`--call-graph fp` で取り直すと、main が眠ったままで 3.91 s、main 起床で 0.26 s だった（[profile-biryani-0020](profile-biryani-0020.md)）。

グローバル GC は、前回残った分から zombie のページが 256 枚増えるたびに走る（[`ZOMBIE_PAGES_TRIGGER`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L949)、[`gc_need_global_p`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L9072-L9088)）。
グローバル GC は中のゴミは回収できるが、objspace 自体は減らせない。

### biryani での現れ方（-c25 -m50、プールなし）

リクエスト数を変えた計測（各 1 回）:

| `-n` | 4.0.5 | 4.1.0 | 4.0.5 の最大 RSS | 4.1.0 の最大 RSS |
|---|---|---|---|---|
| 5,000 | 8,935 req/s | 11,629 req/s | 62 MB | 124 MB |
| 10,000 | 6,582 | 12,126 | 74 MB | 184 MB |
| 20,000 | 9,370 | 10,350 | 81 MB | 297 MB |
| 40,000 | 10,363 | 7,403 | 88 MB | 541 MB |
| 80,000 | 9,738 | **5,624** | 91 MB | **1,005 MB** |

main Ractor を 10 ms ごとに起こした場合との比較（3 回平均、失敗 0）:

| | `-n` | main は眠ったまま | main 起床（10 ms ごと） |
|---|---|---|---|
| 4.0.5 | 10,000 | 8,615 req/s | 8,722 req/s |
| | 50,000 | 9,159 | 9,758 |
| 4.1.0 | 10,000 | 11,106 | 13,719 |
| | 50,000 | **6,922** | **15,178** |

- 4.0.5 では差が小さい。main を起こすこと自体が速さを変えているわけではない
- 4.1.0 の 50,000 リクエストでの最大 RSS は、約 660 MB → 141〜172 MB（別に書いた小さなサーバーで 3 回ずつ）
- gdb で数えた `vm->gc.zombie_objspaces_count`（配列全体、2026-12-27）は、10,000 リクエスト後に 10,051、さらに 40,000 リクエスト後に 50,101。リクエスト数（= Stream Ractor の数）とほぼ一致し、1 つも吸収されていない。main を起こすと 2,025 と 1,782 で頭打ちになる

### biryani を使わない再現

`load/repro_orphan_objspace_main_blocked.rb`: 非 main の Ractor が、Ractor を 1 つずつ作っては終わらせる（join はしない）。main は眠ったまま（blocked）か、10 ms ごとに起きる（awake）。

| 4.1.0 | 最初の 10,000 個 | 最後の 10,000 個（計 50,000 個） | 50,000 個目の RSS |
|---|---|---|---|
| blocked | 0.47 s | **1.50 s** | **590 MB** |
| awake | 0.41 s | 0.39 s | 109 MB |

- 4.0.5 はどちらでも所要時間がほぼ一定で（10,000 個あたり 0.16〜0.36 s）、RSS は 12 MB のまま
- 4.1.0-preview1 でも起きる。20,000 個で blocked が 1,548 MB、awake が 579 MB
- `GC.stat(process: true)` のグローバル GC の回数は blocked 67 回、awake 16 回。GC の合計時間は 1.73 s と 0.50 s（各 2 回、ほぼ同じ値）

### `join` では直らず、`value` なら避けられる（2026-12-28）

main は `Ractor#join` で待ったまま、作る側の後始末だけを変えた（4.1.0、Ractor 50,000 個、各 1 回）。

| 作る側 | 最初の 10,000 個 | 最後の 10,000 個 | 50,000 個目の RSS |
|---|---|---|---|
| 何もしない | 0.47 s | 1.59 s | 590 MB |
| `r.join` | 0.45 s | 1.61 s | 590 MB |
| `r.value` | 0.26 s | 0.24 s | 26 MB |

- 吸収するのは `value` だけで、呼んだ Ractor の objspace に入る（[`ractor_sync.c:1081`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L1081)）。ソースのコメントの "unjoined" は、`join` だけ呼んだ場合も含む
- `value` は今の実装での回避策。結果が要らなくても、全 Ractor の参照を持ち続けて呼ぶ必要がある
- 報告には、全 Ractor を `join` する再現コードを載せた。4.1.0 は 591 MB、master `a95e14bac8` は 587 MB。main Ractor に 10 ms ごとに起きるスレッドを足すと 105 MB と 116 MB。孤児は 50,000 個目で 49,560 個、スレッドを足すと 0 個

main Ractor のどのスレッドが動いてもジョブは走る（[`rb_postponed_job_trigger_for_ractor`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/vm_trace.c#L1968-L1986) のコメント）。たまるのは、main Ractor の全スレッドがブロックしている間である。

### biryani の README と同じ形のサーバー（2026-12-28）

main Ractor が `accept` で待つだけの構成でも起きる（`-n50000 -c25 -m50`、2 回平均）。

| | スループット | 最大 RSS | `zombie_objspaces` の件数 |
|---|---|---|---|
| 4.0.5 | 9,933 req/s | 88 MB | — |
| 4.1.0 | 8,024 req/s | 671 MB | 50,050（2 回とも） |
| 4.1.0、main Ractor に 10 ms ごとに起きるスレッドを追加 | 16,040 req/s | 160 MB | 460 / 1,607 |

負荷の後に接続を 1 本足すと、`accept` から戻って吸収が走り、50,050 → 55 / 387 個に減った。

### 直し方の実験（2026-12-28）

main を起こす案と、孤児を見つけた Ractor 自身が吸収する案を実験ビルドで試した。どちらでも滞留はなくなり、main が眠ったままの biryani（`-n50000`）は 7,368 → 約 15,900 req/s、最大 RSS は 658 → 約 150 MB になった。
原因の説明が正しいことの裏付けにもなる。→ [contributions/orphan-objspace-main-blocked](../contributions/orphan-objspace-main-blocked.md)

### 影響を受ける使い方

次の 2 つがそろうと起きる。

- 非 main の Ractor が Ractor を作り、`value` を呼ばずに捨てる（`join` を呼んでも同じ）
- main Ractor の全スレッドが長くブロックしている（`sleep`、`Ractor#join`、`Thread#join`、`accept` など）

main Ractor でサーバーを起動して `sleep` する構成は、これに当たる。Stream Ractor をプール化すれば Ractor がほとんど終了しないので起きない。

### 上流の状況（2026-12-28 時点）

- 関連する報告は [Bug #22454](https://bugs.ruby-lang.org/issues/22454)（終了した Ractor のヒープがグローバル GC でしか回収されず、メモリが増え続ける）。`7a39a7a957` などで改善し、2026-12-23 にクローズされた。再現コードは main から `join` しているので、main がブロックする場合は含まれていない
- master の先頭（`a95e14bac8`）でも再現した。最小版の 50,000 個で RSS 587 MB、main を起こすと 100 MB。`rb_gc_objspace_disown` は 4.1.0 と同じ
- bugs.ruby-lang.org と ruby/ruby の PR を検索した範囲では、main がブロックする場合の報告は見つからなかった。そのため [Bug #22839](https://bugs.ruby-lang.org/issues/22839) として報告した

## 関連ページ

- [profile-ruby-410](profile-ruby-410.md) — このときの CPU / wall time の内訳
- [per-ractor-gc-ractor-churn-cost](per-ractor-gc-ractor-churn-cost.md) — Ractor の使い捨てコスト（Q8）
- [contributions/orphan-objspace-main-blocked](../contributions/orphan-objspace-main-blocked.md) — 報告した issue（Bug #22839）と直し方の検討
- [scenarios/ruby-410-release](../scenarios/ruby-410-release.md)

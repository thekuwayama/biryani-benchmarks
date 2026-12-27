---
date: 2026-12-27
tags: [finding]
---

# main Ractor が眠っていると、終了した Ractor の objspace がたまり続ける（4.1.0）

Ruby 4.1.0 では、join されずに終わった Ractor の objspace を main Ractor が吸収する。その依頼は main Ractor を起こさないので、main が `sleep` などでブロックしていると吸収が進まず、objspace がたまり続ける。
biryani（main は眠ったまま）では、リクエスト数に比例して RSS が増え、スループットが落ちる。80,000 リクエストでは RSS が 1 GB になり、スループットは 4.0.5 の約 58% まで下がった。
main Ractor を 10 ms ごとに起こすだけで、50,000 リクエストのスループットは 6,922 → 15,178 req/s（約 2.2 倍）になる。Q8 に「残る問い」として書いていた仮説を裏付ける結果である。

## 詳細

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
- gdb で数えた `vm->gc.zombie_objspaces_count` は、10,000 リクエスト後に 10,051、さらに 40,000 リクエスト後に 50,101。リクエスト数（= Stream Ractor の数）とほぼ一致し、1 つも吸収されていない。main を起こすと 2,025 と 1,782 で頭打ちになる

### biryani を使わない再現

`load/repro_orphan_objspace_main_blocked.rb`: 非 main の Ractor が、Ractor を 1 つずつ作っては終わらせる（join はしない）。main は眠ったまま（blocked）か、10 ms ごとに起きる（awake）。

| 4.1.0 | 最初の 10,000 個 | 最後の 10,000 個（計 50,000 個） | 50,000 個目の RSS |
|---|---|---|---|
| blocked | 0.47 s | **1.50 s** | **590 MB** |
| awake | 0.41 s | 0.39 s | 109 MB |

- 4.0.5 はどちらでも所要時間がほぼ一定で（10,000 個あたり 0.16〜0.36 s）、RSS は 12 MB のまま
- 4.1.0-preview1 でも起きる。20,000 個で blocked が 1,548 MB、awake が 579 MB
- `GC.stat(process: true)` のグローバル GC の回数は blocked 67 回、awake 16 回。GC の合計時間は 1.73 s と 0.50 s（各 2 回、ほぼ同じ値）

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

[Feature #22227](https://bugs.ruby-lang.org/issues/22227) の設計の説明にも、join されずに回収された Ractor の objspace は「main の次の safepoint で」main に統合すると書かれている（回収に気づくのが sweep の途中なので、postponed job にしている）。
main が長く safepoint に来ない場合については触れていない（§2.5）。

たまった objspace は、メモリだけでなく CPU も使う（FlameGraph、50,000 リクエスト、[profile-ruby-410](profile-ruby-410.md)）:

| | main は眠ったまま | main 起床 | 理由 |
|---|---|---|---|
| `gc_start_global` | 0.76 s | 0.02 s | グローバル GC は全 objspace を順に処理する。たまるほど 1 回が重くなる |
| `rb_gc_objspace_disown` | 0.43 s | 0.02 s | `zombie_objspaces` を先頭から線形に探す（1 回 O(N)） |
| `clock_gettime` | 1.03 s | 0.11 s | 呼び出し元はスタックを復元できず未確認 |
| CPU 時間の合計 | 10.96 s | 6.09 s | |

グローバル GC は、前回残った分から zombie のページが 256 枚増えるたびに走る（[`ZOMBIE_PAGES_TRIGGER`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L949)、[`gc_need_global_p`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L9072-L9088)）。
グローバル GC は中のゴミは回収できるが、objspace 自体は減らせない。

### 影響を受ける使い方

次の 2 つがそろうと起きる。

- 非 main の Ractor が Ractor を作り、`value` / `join` を呼ばずに捨てる
- main Ractor が長くブロックしている（`sleep`、`Ractor#join`、`Thread#join`、`accept` など）

main Ractor でサーバーを起動して `sleep` する構成は、これに当たる。Stream Ractor をプール化すれば Ractor がほとんど終了しないので起きない。

### 上流の状況（2026-12-27 時点）

- 関連する報告は [Bug #22454](https://bugs.ruby-lang.org/issues/22454)（終了した Ractor のヒープがグローバル GC でしか回収されず、メモリが増え続ける）。`7a39a7a957` などで改善し、2026-12-23 にクローズされた。再現コードは main から `join` しているので、main がブロックする場合は含まれていない
- master の `rb_gc_objspace_disown` は 4.1.0 と同じ
- bugs.ruby-lang.org と ruby/ruby の PR を検索した範囲では、main がブロックする場合の報告は見つからなかった

## 関連ページ

- [profile-ruby-410](profile-ruby-410.md) — このときの CPU / wall time の内訳
- [per-ractor-gc-ractor-churn-cost](per-ractor-gc-ractor-churn-cost.md) — Ractor の使い捨てコスト（Q8）
- [contributions/orphan-objspace-main-blocked](../contributions/orphan-objspace-main-blocked.md) — issue 候補
- [scenarios/ruby-410-release](../scenarios/ruby-410-release.md)

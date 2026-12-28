---
date: 2026-12-28
tags: [finding]
---

# 4.0.5 で Ractor の使い捨てが重い理由 — 終了した Ractor が借りていたページが空きリストに戻らない（Q9）

Ruby 4.0.5 では、Ractor が終了しても、確保用に借りていたヒープページが `free_pages` リストに戻らず、次の GC まで使えない。
Ractor を使い捨てると、オブジェクトをほとんど確保しなくても空きページが尽きて minor GC が走る。GC は全 Ractor をバリアで止めるので、futex も増える。
ページを戻す修正を入れると、biryani（`-c25 -m50`、プールなし）は **10,260 → 16,634 req/s（+62%）** になった。
4.1.0 は Ractor ごとにヒープを持つので、この問題はない。

> 記述と permalink は v4.0.5（`64336ffd0e`）時点。4.0.7 と `ruby_4_0` ブランチの先頭（2026-12-28 に確認）でも、該当の関数は同じである。

## 詳細

### 仕組み

```mermaid
flowchart TD
    A["Ractor が最初に確保する"] --> B["heap_next_free_page:<br/>free_pages からページを 1 枚外して借りる"]
    B --> C["Ractor 終了:<br/>残りのスロットを page->freelist に戻す"]
    C --> D["ページは free_pages に戻らない"]
    D --> E["次の Ractor は別のページを借りる"]
    E --> F["free_pages が尽きる → minor GC"]
    F --> G["バリアで全 Ractor を止める → futex"]
    F --> H["sweep が free_pages を作り直す"]
    H --> A
```

| 関数 | 内容 |
|---|---|
| [`heap_next_free_page`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L2296-L2312) | `free_pages` の先頭のページをリストから外す。リストが空なら `heap_prepare` |
| [`ractor_cache_set_page`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L2315-L2334) | ページの空きスロットをすべて Ractor のキャッシュに移し、`free_slots` を 0 にする |
| [`rb_gc_impl_ractor_cache_free`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L6278-L6285) | Ractor の終了時に呼ばれ、`gc_ractor_newobj_cache_clear` を呼ぶ |
| [`gc_ractor_newobj_cache_clear`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L3726-L3750) | 残りのスロットを `page->freelist` に戻す。**`free_pages` へのつなぎ直しはしない** |
| [`heap_prepare`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L2062-L2125) | 空きページがなく、新しいページも作れなければ `gc_start(GPR_FLAG_NEWOBJ)` |

`gc_ractor_newobj_cache_clear` は GC の開始時にも使われる。そのときは直後の sweep が `free_pages` を作り直すので、つなぎ直さなくても困らない。Ractor の終了時だけ問題になる。

### GC の原因（マイクロベンチ）

`Ractor.new { 1 }.value` を 10,000 回（`load/repro_ractor_free_page_leak.rb`）:

| | GC 回数 | 理由 |
|---|---|---|
| 4.0.5 | **999**（Ractor 10 個に 1 回） | すべて `newobj` の minor GC |
| 4.0.5 + 修正 | **44** | すべて `newobj` の minor GC |

Ractor 1 つが確保するオブジェクトは 24 個しかない。malloc の増加量も上限に遠く、Q9 で挙げた「malloc かスレッドスタックが GC を起こしている」という見方は外れた。

### 修正の実験

終了時にだけ、借りていたページを `free_pages` に戻す（差分は [contributions/ractor-cache-free-page-relink](../contributions/ractor-cache-free-page-relink.md)）。
v4.0.5 の同じツリーから無修正版と修正版の `libruby.so` をビルドし、`LD_LIBRARY_PATH` で差し替えて交互に実行した（biryani v0.0.18、`-c25 -m50 -n30000`、Lima VM 4 CPU）。

| | 無修正（4 回平均） | **修正（4 回平均）** | 無修正 + プール 8（3 回平均） | 修正 + プール 8（3 回平均） |
|---|---|---|---|---|
| スループット | 10,260 req/s | **16,634 req/s** | 20,983 req/s | 20,866 req/s |
| GC 回数 | 346 | 148 | 169 | 190 |
| GC 時間（`GC.stat[:time]`） | 1,047 ms | 462 ms | 266 ms | 282 ms |
| 最大 RSS | 85 MB | 56 MB | 35 MB | 34 MB |

- プールなしとプール 8 の差の約 6 割が、この修正で埋まった。残りは、Ractor の生成と終了そのもののコストなどと考えている（内訳は分けていない）
- プール化すると Ractor がほとんど終了しないので、修正の効果は出ない。仮説と合う

### futex の発生源

同じ条件で 1 回ずつ数えた（`perf probe` と `syscalls:sys_enter_futex`。計測の負荷で遅くなる）:

| 呼び出し回数 | 無修正 | 修正 | 無修正 + プール 8 |
|---|---|---|---|
| [`rb_ractor_sched_barrier_start`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/thread_pthread.c#L1392)（全 Ractor を止める） | 11,605 | **2,652** | 2,404 |
| [`rb_ractor_sched_barrier_join`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/thread_pthread.c#L1494)（止まる側） | 122,316 | **25,201** | 17,195 |
| futex | 704,950 | 323,644 | 173,652 |

- futex の呼び出し元で最も多いのは、割り込みの確認や I/O の前後で `vm_lock_enter` からバリアに参加し、`pthread_cond_wait` と mutex の unlock をするところだった。Ractor の開始と終了の同期も出てくるが、それより少ない
- バリアの開始が GC の回数よりずっと多いのは、lazy sweep などの続き（`gc_continue`）でもそのつどバリアを張るためと考えている。GC 1 回あたりに直すと約 34 回になる（GC 以外が張るバリアも含む）
- CPU（perf、`-n10000`、1 回）でも、バリアは 15.2% → プール 8 で 5.3%、futex は 14.6% → 5.3%

これまでの FlameGraph（dwarf）では futex の呼び出し元のスタックが切れていた。`--call-graph fp` なら aarch64 で最後までたどれる。

### 4.1.0 では

- Ractor ごとに objspace を持つようになり、`gc_ractor_newobj_cache_clear` ごとなくなった。main Ractor の GC は上のマイクロベンチで 2 回だけ
- `-n10000`、main を 10 ms ごとに起こした条件（各 1 回）では、バリアの CPU は 0.6%、futex は 5.0%。代わりに、ヒープの sweep 13.4%、ページフォルト 8.3%、`madvise` / `mmap` など 7.8% がかかる
- 4.1.0 に残る使い捨てのコストは、4.0.5 とは別物である（[per-ractor-gc-ractor-churn-cost](per-ractor-gc-ractor-churn-cost.md)、[orphan-objspace-main-blocked](orphan-objspace-main-blocked.md)）

### 注意点

- 4.0.5 と 4.1.0 を比べた過去のスループットには、この問題の分が含まれている。修正した 4.0.5 は、プールなしの 4.1.0（`-n10000` で 10,992 req/s）より速い可能性がある。条件が違うので、比べるなら取り直しが必要
- 4.0 より前の Ruby でも起きるかは確かめていない

## 関連ページ

- [contributions/ractor-cache-free-page-relink](../contributions/ractor-cache-free-page-relink.md) — 修正の差分（上流には提案しない）
- [scenarios/stream-ractor-pool](../scenarios/stream-ractor-pool.md) — Q9 のきっかけになったプール化の計測
- [per-ractor-gc-ractor-churn-cost](per-ractor-gc-ractor-churn-cost.md) — 4.1 での使い捨てのコスト（Q8）
- [profile-ruby-410](profile-ruby-410.md) — 4.0.5 と 4.1.0 の CPU 内訳
- [questions/README](../questions/README.md) — Q9

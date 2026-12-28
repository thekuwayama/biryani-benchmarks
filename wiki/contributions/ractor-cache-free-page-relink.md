---
date: 2026-12-28
type: pr
status: クローズ
---

# 終了した Ractor が借りていたページを free_pages に戻す（Ruby 4.0 系のみ）

> **2026-12-28 クローズ（提案しない）**: 4.0 系の Ractor は実験的機能で、4.1 以降は per-Ractor GC で該当のコードがなくなった。
> 実験的機能の性能改善を、master にないコードのために安定版ブランチだけへ入れる理由は弱い。4.0 で困る場合は、4.1 に上げるか Ractor をプール化すればよい。
> 以下は、Q9 の原因を確かめたときの修正の記録。

> 対象は `ruby_4_0` ブランチだけ。4.1 以降は per-Ractor GC で該当のコードがなくなった。permalink は v4.0.5（`64336ffd0e`）。

## 問題・提案

Ractor が終了すると、確保用に借りていたページの残りスロットは `page->freelist` に戻るが、ページは `heap->free_pages` に戻らない。
次の GC まで使えないので、Ractor を使い捨てると約 10 個ごとに minor GC が走り、そのたびに全 Ractor が止まる。

提案: `rb_gc_impl_ractor_cache_free` で、空きスロットが残っているページを `free_pages` に戻す。

```c
struct heap_page *pages[HEAP_COUNT];
for (size_t i = 0; i < HEAP_COUNT; i++) {
    rb_ractor_newobj_heap_cache_t *hc = &((rb_ractor_newobj_cache_t *)cache)->heap_caches[i];
    pages[i] = hc->freelist ? hc->using_page : NULL;
}
gc_ractor_newobj_cache_clear(cache, NULL);
/* Put partially used pages back on the free-page list. */
for (size_t i = 0; i < HEAP_COUNT; i++) {
    struct heap_page *page = pages[i];
    if (!page) continue;
    int n = 0;
    asan_unlock_freelist(page);
    for (struct free_slot *f = page->freelist; f; f = f->next) n++;
    page->free_slots = n;
    heap_add_freepage(&heaps[i], page);
}
```

## 根拠（ベンチマーク・プロファイラ結果へのリンク）

- 再現スクリプト `load/repro_ractor_free_page_leak.rb`（標準ライブラリも不要）: Ractor 10,000 個で GC 999 回 → 44 回
- biryani（`-n30000 -c25 -m50`、4 回平均）: 10,260 → 16,634 req/s（+62%）、最大 RSS 85 → 56 MB
- バリアの開始 11,605 → 2,652 回、futex 704,950 → 323,644 回
- テスト: `bootstraptest/test_ractor.rb`、`test_ractor.rb`・`test_gc.rb`・`test_gc_compact.rb` の結果は無修正版と同じ。`RGENGC_CHECK_MODE=1` のビルドでも assert は出なかった（2 件のエラーは、テスト用拡張 `-test-/stack` をビルドしていないためで、無修正版でも出る）
- 詳細: [findings/ractor-exit-free-page-leak](../findings/ractor-exit-free-page-leak.md)

## 関連する ruby/ruby のコード

| ファイル | 行 | 内容 |
|----------|---|------|
| [`gc/default/default.c`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L6278-L6285) | 6278-6285 | `rb_gc_impl_ractor_cache_free`（修正する場所） |
| [`gc/default/default.c`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L3726-L3750) | 3726-3750 | `gc_ractor_newobj_cache_clear` |
| [`gc/default/default.c`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L2296-L2312) | 2296-2312 | `heap_next_free_page` |
| [`gc/default/default.c`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/gc/default/default.c#L1665-L1677) | 1665-1677 | `heap_add_freepage` |
| [`ractor.c`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/ractor.c#L446-L448) | 446-448 | Ractor の終了処理。VM ロックを取った状態で呼ぶ |

## 懸念点

- **受け入れられるかが最大の不確定要素**。安定版ブランチは master の修正の backport が基本で、master にないコードの性能改善が入るかは分からない。まず bugs.ruby-lang.org で、4.0 系だけの問題として相談するのがよい
- incremental marking や lazy sweep の途中でページを戻しても安全かは、テストで問題が出なかっただけで、コード上の確認は済んでいない
- 空きスロットを数えるために freelist をたどる。終了のたびに最大でヒープの数 × 1 ページ分かかる
- 再発を防ぐテスト（Ractor を多数作っても GC の回数が増えないこと）が要る

## 次のステップ

1. sweep / marking の途中で Ractor が終了する場合の安全性を、コードで確かめる
2. 既報を確かめる。2026-12-28 に ruby/ruby の PR と Web を検索した範囲では見つからなかった。[Bug #18014](https://bugs.ruby-lang.org/issues/18014) は、終了した Ractor の freelist 自体が失われる問題で、修正済み。今回はその残りに当たる
3. `ruby_4_0` の先頭で再現と `make test-all` を確かめる
4. 人間が内容を理解したうえで、報告を判断する（この wiki からは提出しない）

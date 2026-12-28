---
date: 2026-12-27
updated: 2026-12-28
type: issue
status: 提出済み
---

# main Ractor がブロックしていると、終了した Ractor の objspace が吸収されずにたまり続ける

> **2026-12-28 提出**: [Bug #22839](https://bugs.ruby-lang.org/issues/22839)（Per-Ractor GC: heaps of terminated Ractors are not reclaimed while the main Ractor is blocked）
>
> **2026-12-28 更新**: 吸収を main に限っている理由を調べ、直し方を 2 つ実験ビルドで試した。どちらも滞留がなくなり、biryani（`-n50000`）は 7,368 → 約 15,900 req/s になった。
> 性能の差はないので、選ぶ基準は main を起こす副作用と、pin の扱いになる。

## 問題・提案

per-Ractor GC では、`Ractor#value` を呼ばれずに回収された Ractor の objspace（孤児）を、main Ractor の postponed job が吸収する。
この依頼は main Ractor を起こさないので、main が `sleep` や `join` でブロックしていると、objspace が終了した Ractor の数だけたまる。
RSS が増え続けるうえ、グローバル GC と `rb_gc_objspace_disown` がたまった数に比例して重くなり、Ractor の生成も遅くなる。4.0.5 では起きない。`Ractor#join` を呼んでも直らない。

**実装の想定と実際がずれている**: 孤児を登録する表 `zombie_objspaces` のコメントには「[多くても数十エントリ](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4626-L4628)」（at most a few dozen entries）とある。main が眠っていると、50,000 リクエストで **50,101 エントリ**になった。

## なぜ main に吸収させているのか

コミットメッセージと Feature #22227 には理由の説明がない。コードから分かる範囲では、ヒープの統合そのものは main に依存していない。

| 項目 | main でなければならないか | 根拠 |
|---|---|---|
| ヒープの統合 | いいえ | [`objspace_absorb`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L10222) の条件は「dst は呼び出したスレッド自身の objspace」。`Ractor#value` は、どの Ractor でも [`rb_gc_objspace_absorb_into_current`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L1081) で吸収している |
| 依頼先が生きていること | main なら確実 | [`rb_postponed_job_trigger_for_ractor`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/vm_trace.c#L1956) のコメントに「終了した Ractor に送るのは危険。main は常に安全」とある |
| pin の引き継ぎ | **はい（今の実装では）** | [`ractor_free`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L513) が、`rb_gc_register_mark_object` などの pin を main に移す。別の Ractor が objspace を吸収すると、pin と実体が分かれる |

## 試した直し方

v4.1.0 に両方の案を入れ、環境変数で切り替えて同じバイナリで比べた。

- **wake（案 A）**: グローバル GC が終わり、バリアを解いた後に、孤児がいれば `rb_threadptr_interrupt` で main を起こす
- **driver（案 C）**: 孤児を見つけた Ractor（グローバル GC を実行した Ractor）自身に、吸収ジョブを依頼する。確保の途中で GC を起こした Ractor なので、動いている。pin を持つ孤児だけは、これまでどおり main に任せる

案 B（グローバル GC の中で吸収する）は、「見つけた GC サイクルの中では統合しない」という今の設計に反し、停止時間も延びるので試していない。

| biryani v0.0.18、`-c25 -m50 -n50000`（main は眠ったまま、3 回平均） | 現状 | wake | driver |
|---|---|---|---|
| スループット | 7,368 req/s | **15,957** | **15,922** |
| 最大 RSS | 658 MB | 142 MB | 153 MB |
| グローバル GC | 68 回 | 23 回 | 21 回 |

| `load/repro_orphan_objspace_main_blocked.rb`（main は眠ったまま） | 現状 | wake | driver |
|---|---|---|---|
| 最後の 10,000 個（計 50,000 個） | 1.50 s | 0.30 s | 0.37 s |
| 50,000 個目の RSS | 591 MB | 105 MB | 116 MB |
| 400,000 個目の RSS | — | 138 MB | 148 MB |

- RSS は 80,000 個から 400,000 個まで 115〜156 MB の間で、頭打ちになる
- main を 10 ms ごとに起こす回避策（15,711 req/s、160 MB）と同じ水準

**テスト**: `bootstraptest/test_ractor.rb` は全件成功。`test_ractor.rb` と `test_gc.rb` で落ちた 13 件は現状と同じもので、テスト用拡張（`-test-/*`）をビルドしていないことが原因。
短命な Ractor が孤児を作ってすぐ終わる場合と、孤児が finalizer を持つ場合のストレスも、`RGENGC_CHECK_MODE=1` のビルドを含めて成功した。

### どちらがよいか

| | wake | driver |
|---|---|---|
| 変更の大きさ | 小さい。吸収先は main のまま | 中くらい。pin を持つ孤児を分ける必要がある |
| main が起こせないとき（GVL を持ったまま長い C の処理をしている、unblock 関数がない） | **たまり続ける** | たまらない（pin を持つ孤児を除く） |
| main への影響 | グローバル GC のたびに main のブロックが中断される。C 拡張の `rb_thread_call_without_gvl` が途中で戻ることがある | ない |
| 吸収の負担 | main | 見つけた Ractor。吸収した後の GC は full になり、孤児の finalizer もそこで走る |
| 依頼先が先に終わったとき | 起きない | その依頼は捨てられ、次に孤児が見つかるまで残る |

**driver のほうが筋がよいと考えている**。main の状態に左右されず、`Ractor#value` と同じ「自分の objspace に吸収する」形に収まるため。ただし pin の扱いは設計者の判断が要る。issue では両方を選択肢として示すのがよい。

## 根拠（ベンチマーク・プロファイラ結果へのリンク）

- 再現スクリプト `load/repro_orphan_objspace_main_blocked.rb`（標準ライブラリも不要）: 50,000 個で RSS 590 MB、10,000 個あたりの所要時間は 0.47 s → 1.50 s。main を 10 ms ごとに起こすと 109 MB、0.4 s 前後で一定
- biryani（`-n50000 -c25 -m50`、3 回平均、2026-12-27）: 6,922 req/s → main を起こすと 15,178 req/s。4.0.5 は 9,159 req/s
- gdb で見た `zombie_objspaces_count`: 50,101（main を起こすと 1,782）
- 詳細: [findings/orphan-objspace-main-blocked](../findings/orphan-objspace-main-blocked.md)、[findings/profile-ruby-410](../findings/profile-ruby-410.md)

## 関連する ruby/ruby のコード

| ファイル | 行 | 内容 |
|----------|---|------|
| [`gc.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4706-L4733) | 4706-4733 | `rb_gc_objspace_disown`（線形探索と、main への依頼） |
| [`gc.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4886-L4915) | 4886-4915 | `objspace_absorb_disowned_zombies` / `gc_orphan_merge_job`（main で走る吸収） |
| [`vm_trace.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/vm_trace.c#L1968-L1986) | 1968-1986 | `rb_postponed_job_trigger_for_ractor`（相手を起こさない） |
| [`ractor.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L513-L519) | 513-519 | `ractor_free`（pin を main に移す） |
| [`gc/default/default.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L9072-L9088) | 9072-9088 | `gc_need_global_p`（zombie のページ数によるグローバル GC） |

master の先頭（`a95e14bac8`、2026-12-28）でも、`rb_gc_objspace_disown` は同じである。

## 次のステップ

1. [Bug #22839](https://bugs.ruby-lang.org/issues/22839) への返信を待つ。直し方は 2 案を短く挙げただけで、実験の数字と pin の扱いは書いていない。聞かれたら、このページの内容をもとに人間が答える
2. PR まで進めるなら、テスト用拡張（`-test-/*`）もビルドして `make test-all` を通し、pin を持つ孤児のテストを足す

## 懸念点

- pin を持つ孤児が main で吸収されることは、コードで分けただけで、専用のテストはしていない
- wake で C 拡張のブロックが途中で戻る影響は、コードからの推測で、試していない
- `zombie_objspaces` の線形探索は残る。たまらなくなれば数は小さいので、直さなくても影響は小さい

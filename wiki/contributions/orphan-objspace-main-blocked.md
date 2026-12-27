---
date: 2026-12-27
type: issue
status: 候補
---

# main Ractor がブロックしていると、終了した Ractor の objspace が吸収されずにたまり続ける

## 問題・提案

per-Ractor GC では、join されずに回収された Ractor の objspace を、main Ractor の postponed job が吸収する。
この依頼は main Ractor を起こさないので、main が `sleep` や `join` でブロックしていると、objspace が終了した Ractor の数だけたまる。
RSS が増え続けるうえ、グローバル GC と `rb_gc_objspace_disown` がたまった数に比例して重くなり、Ractor の生成も遅くなる。4.0.5 では起きない。

考えられる直し方（どれも未検証）:

- **案 A**: たまった数やページ数がしきい値を超えたら、main Ractor を起こす
- **案 B**: グローバル GC の中で、持ち主のいない objspace を吸収する。全 Ractor が止まっているので競合しないが、停止時間は延びる
- **案 C**: main 以外の Ractor も吸収できるようにする。main に限っている理由を先に調べる必要がある

`zombie_objspaces` の線形探索は、objspace に自分の添字を持たせれば O(1) にできる。たまらなくなれば効果は小さい。

## 根拠（ベンチマーク・プロファイラ結果へのリンク）

- 再現スクリプト `load/repro_orphan_objspace_main_blocked.rb`（標準ライブラリも不要）: 50,000 個で RSS 590 MB、10,000 個あたりの所要時間は 0.47 s → 1.50 s。main を 10 ms ごとに起こすと 109 MB、0.4 s 前後で一定
- biryani（`-n50000 -c25 -m50`、3 回平均）: 6,922 req/s → main を起こすと 15,178 req/s。4.0.5 は 9,159 req/s
- gdb で見た `zombie_objspaces_count`: 50,101（main を起こすと 1,782）
- 詳細: [findings/orphan-objspace-main-blocked](../findings/orphan-objspace-main-blocked.md)、[findings/profile-ruby-410](../findings/profile-ruby-410.md)

## 関連する ruby/ruby のコード

| ファイル | 行 | 内容 |
|----------|---|------|
| [`gc.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4706-L4733) | 4706-4733 | `rb_gc_objspace_disown`（線形探索と、main への依頼） |
| [`gc.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc.c#L4886-L4915) | 4886-4915 | `objspace_absorb_disowned_zombies` / `gc_orphan_merge_job`（main で走る吸収） |
| [`vm_trace.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/vm_trace.c#L1968-L1986) | 1968-1986 | `rb_postponed_job_trigger_for_ractor`（相手を起こさない） |
| [`gc/default/default.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/gc/default/default.c#L9072-L9088) | 9072-9088 | `gc_need_global_p`（zombie のページ数によるグローバル GC） |

## 次のステップ

1. 吸収先を main に限っている理由を、実装したコミットで確かめる。[Feature #22227](https://bugs.ruby-lang.org/issues/22227) §2.5 には「main の次の safepoint で統合する」とだけあり、main がブロックしている場合には触れていない
2. 案 A を実験ビルドで試し、再現スクリプトと biryani で効果を見る
3. 人間が内容を理解したうえで、bugs.ruby-lang.org への報告を判断する。[Bug #22454](https://bugs.ruby-lang.org/issues/22454)（クローズ済み）の残りの場合として書くと伝わりやすい（この wiki からは提出しない）

## 懸念点

- main を起こす設計にすると、終了した Ractor が多いときに main の処理が割り込まれ続ける。しきい値か間隔が要る
- awake でも RSS は 50,000 個で 109 MB まで少しずつ増えた。頭打ちになるかは確かめていない

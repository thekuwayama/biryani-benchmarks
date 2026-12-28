---
date: 2026-05-17
updated: 2026-12-28
tags: [contribution]
---

# Contributions — ruby/ruby コントリビュート候補

## 判断基準

コントリビュートとして提出するには：
1. ベンチマーク数値で裏付けられている
2. プロファイラ結果（rperf / perf）で根拠がある
3. ruby/ruby の関連コードが特定できている
4. 再現可能なシナリオがある

## マージ済み

| 候補 | 状態 |
|------|------|
| `default_max_cpu` を物理 CPU 数に | **マージ済み（e98f95b4fd）** |

詳細: [contributions/default-max-cpu-cpu-count](default-max-cpu-cpu-count.md)

## 提出済み

| 候補 | 状態 |
|------|------|
| main Ractor がブロックしていると、終了した Ractor の objspace が吸収されずにたまり続ける | 提出済み（issue、[Bug #22839](https://bugs.ruby-lang.org/issues/22839)）。4.1.0 と master で再現、再現スクリプトあり。直し方 2 案を実験済み（どちらも約 2.2 倍） |

詳細: [contributions/orphan-objspace-main-blocked](orphan-objspace-main-blocked.md)

## 調査中

| 候補 | 状態 |
|------|------|
| `objspace_absorb` の free page 連結を O(N²) → O(src) に | 調査中（コードは 4.1.0 にも残るが、遅さは 4.1.0 では再現しない。根拠の取り直しが必要） |

詳細: [contributions/objspace-absorb-free-pages-tail](objspace-absorb-free-pages-tail.md)

## クローズ済み

| 候補 | 理由 |
|------|------|
| SNT 補充オーバーヘッド削減（ヒステリシス案） | 前提が誤り。`thread_create_core` は SNT の補充ではなく、SNT の生成は CPU の 0.3% 以下 |
| broadcast → signal | Linux では `pthread_cond_broadcast` は走らない（Win32 のみ） |
| SNT タイムアウト時の nt 解放 + `SNT_KEEP_SECONDS` 有効化 | 上流で ko1 が実装済み（`dce74ebf04` nt 解放、`43793ca21a` SNT retire、`1da2eea37c` `SNT_KEEP_SECONDS` 削除） |
| グローバル GC の取り合いに負けると major GC が minor GC になり、`heap_prepare` が `rb_bug` で落ちる | 上流で修正済み（PR ruby/ruby#19734、`8bf6b129d3`。4.1.0 に入り、`rake load` 30 回で再現せず） |
| 4.1 で IO を Ractor にコピーで渡せない | 上流の仕様（`db143863e8` がコピー時の `Ractor::Error` をテストで固定）。`move: true` で渡す |
| 終了した Ractor が借りていたページを `free_pages` に戻す（4.0 系のみ） | 提案しない。4.0 系の Ractor は実験的機能で、4.1 以降は該当のコードがない |

詳細: [contributions/snt-replenishment-overhead](snt-replenishment-overhead.md), [contributions/cond-signal-vs-broadcast](cond-signal-vs-broadcast.md), [contributions/snt-keep-seconds-enable](snt-keep-seconds-enable.md), [contributions/heap-prepare-pooled-page-global-gc](heap-prepare-pooled-page-global-gc.md), [contributions/ractor-io-copy-regression](ractor-io-copy-regression.md), [contributions/ractor-cache-free-page-relink](ractor-cache-free-page-relink.md)

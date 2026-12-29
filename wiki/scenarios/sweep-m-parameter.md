---
date: 2026-05-17
tags: [scenario]
---

# `-m` パラメータスイープ（ストリーム多重化の影響）

`-m`（接続あたり最大同時ストリーム数）を変化させ、スループットとレイテンシへの影響を定量化した。

## 固定パラメータ

| パラメータ | 値 |
|-----------|-----|
| `-n` 総リクエスト数 | 10,000 |
| `-c` 同時接続数 | 50 |
| `-t` ワーカースレッド数 | 10 |
| HTTP メソッド | GET、ボディなし |

## 結果

| `-m` | 同時 Ractor 数（最大） | req/s  | latency mean | latency sd | time to 1st byte mean | time to 1st byte sd |
|------|----------------------|--------|--------------|------------|-----------------------|---------------------|
| 1    | 150                  | 1,140  | 43.52ms      | 3.89ms     | 58.07ms               | 5.41ms              |
| 5    | 350                  | 4,596  | 52.97ms      | 8.86ms     | 69.94ms               | 18.52ms             |
| 10   | 600                  | 5,198  | 94.21ms      | 14.22ms    | 82.15ms               | 25.70ms             |
| 25   | 1,350                | 5,562  | 211.95ms     | 52.70ms    | 223.24ms              | 99.01ms             |
| 50   | 2,600                | **6,183**  | 354.23ms | 79.12ms | 319.16ms            | 154.69ms            |
| 100  | 5,100                | 5,984  | 718.26ms     | 166.72ms   | 547.51ms              | 237.11ms            |

同時 Ractor 数 = 接続数 × (m + 2)（Connection Ractor + recv_loop Ractor + Stream Ractor × m）

## 観察

### スループットは `-m50` でピーク、`-m100` で低下

スループットは `-m1`（1,140 req/s）から `-m50`（6,183 req/s）まで単調増加するが、`-m100`（5,984 req/s）では逆に低下する。4コアの Lima VM で 5,100 の Ractor（= OS スレッド）を動かすと、OS スケジューラのオーバーサブスクリプションが発生し始める。Ractor の生成・コンテキストスイッチコストが実処理を上回る臨界点が `-m50` と `-m100` の間にある。

### レイテンシは `-m` にほぼ線形で増加

| `-m` | latency mean | `-m1` 比 |
|------|--------------|---------|
| 1    | 43ms         | 1.0×    |
| 5    | 53ms         | 1.2×    |
| 10   | 94ms         | 2.2×    |
| 25   | 212ms        | 4.9×    |
| 50   | 354ms        | 8.1×    |
| 100  | 718ms        | 16.5×   |

`-m` を 2 倍にするとレイテンシも約 2 倍になる傾向。同時 Ractor 数の増加 → futex 競合と OS スケジューリング遅延の増大が原因。

### sd の拡大（テールレイテンシの悪化）

`-m` が大きくなるにつれて latency sd も比例して増大（3.89ms → 166.72ms）。GC ポーズや Ractor スケジューリングの不均一性が多数のストリームの中で増幅されている。

### `-m1` の特殊性（遅延 ACK 待ち）

`-m1` のスループットは 1,140 req/s と最低。当初は直列化がボトルネックと考えたが、2026-12-29 に訂正した。
biryani に `TCP_NODELAY` の設定がなく、レスポンスごとに遅延 ACK を約 40 ms 待つことでほぼ説明できる（50 接続 ÷ 43.52 ms ≒ 1,149 req/s）
→ [findings/tcp-nodelay-delayed-ack](../findings/tcp-nodelay-delayed-ack.md)

## 実用上の考察

- **レイテンシ重視**: `-m5`（53ms mean、4,596 req/s）— レイテンシを低く保ちつつ高スループット
- **スループット重視**: `-m50`（354ms mean、6,183 req/s）— ピークスループット
- **`-m100` は最適でない**: スループットで `-m50` に劣り、レイテンシは 2 倍になる

## 関連ページ

- [scenarios/baseline-default](baseline-default.md)
- [findings/latency-stream-multiplexing](../findings/latency-stream-multiplexing.md)
- [findings/tcp-nodelay-delayed-ack](../findings/tcp-nodelay-delayed-ack.md)
- [internals/biryani-ractor-architecture](../internals/biryani-ractor-architecture.md)
- [internals/ractor-port-implementation](../internals/ractor-port-implementation.md)
- [status](../status.md)

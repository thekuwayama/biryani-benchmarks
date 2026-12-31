---
date: 2026-12-29
tags: [finding]
---

# biryani は TCP_NODELAY を設定しておらず、`-m1` で毎回約 40 ms 待つ

> **2026-12-31 追記**: v0.0.19 で `TCP_NODELAY` が設定され、解消した。`-c25 -m1` は 445 → 9,639 req/s になった。Stream Ractor をプールにした場合は、`-m50` でも約 23,000 → 41,000 req/s になる → [scenarios/biryani-0019-yjit](../scenarios/biryani-0019-yjit.md)。以下は v0.0.18 時点の記述。

biryani は HEADERS と DATA を別々の `write` で送る。`TCP_NODELAY` がないため、DATA は Nagle アルゴリズムで HEADERS の ACK を待ち、その ACK はクライアントの遅延 ACK で約 40 ms 遅れる。`TCP_NODELAY` を付けると、`-c25 -m1` は 563 → 6,143 req/s（約 11 倍）になった。

## 証拠

### スループット

中央値。失敗は全条件で 0 件。

| 条件 | `-m1` req/s | `-m1` 平均レイテンシ | `-m50` req/s | `-m50` 平均レイテンシ |
|---|---|---|---|---|
| 現状 | 563 | 44.4 ms | 5,292 | 230 ms |
| `TCP_NODELAY` | 6,143 | 4.05 ms | 5,988（+13%） | 206 ms |
| HEADERS と DATA を 1 回の `write` にまとめる | 5,966 | 4.14 ms | 6,149（+16%） | 203 ms |

現状の `-m1` では、サーバーは CPU を約 0.24 コアしか使わず、ほとんど待っている。

### パケット

`-c1 -m1` を tcpdump で記録した。時刻は直前のパケットからの差。

現状:

```
+ 2.2 ms   server → client  HEADERS（10 B）
+43.7 ms   client → server  ACK            ← 遅延 ACK
+ 0.06 ms  server → client  DATA（11 B）    ← ACK が届くまで送られない
```

`TCP_NODELAY` を付けると、DATA は ACK を待たず、HEADERS の約 0.03 ms 後に出る。

## 原因

- `raw/biryani/lib/biryani/connection.rb` の `send_headers` と `send_data` が、`do_send`（317 行）でフレームごとに `io.write` を呼ぶ。小さい書き込みが 2 回続くので、2 回目が Nagle アルゴリズムの対象になる（計測時点のコード。main `294f090`、PR #93 で 1 回の `write` にまとめられた）
- `raw/biryani/lib` に `TCP_NODELAY` の設定がない

## 直し方の候補

1. **`TCP_NODELAY` を設定する（推奨）**: `Server#run` の `accept` の直後に `setsockopt` を足す
2. **`write` をまとめる**: パケットは減るが、単独では不十分。接続直後の SETTINGS ACK の後で、約 41 ms の待ちが 1 回残った

両方の併用は未計測。

## 計測条件

- Lima VM（aarch64、4 CPU、8 GiB）、Ruby 4.1.0、biryani v0.0.18、`RUBY_MAX_CPU` は未設定
- `h2load -D 10 --warm-up-time=2 -c25 -t10`。現状は 6 回、ほかは 3 回
- 応答は `OK` の 2 バイト
- `TCP_NODELAY` は待ち受けソケットに設定し、accept したソケットに引き継がせた（Linux の動作）。`write` をまとめる条件は、`handle_response` の出力を `StringIO` にためて 1 回で書くパッチで測った

## 関連ページ

- [scenarios/biryani-0019-yjit](../scenarios/biryani-0019-yjit.md)
- [scenarios/sweep-m-parameter](../scenarios/sweep-m-parameter.md)
- [findings/latency-stream-multiplexing](latency-stream-multiplexing.md)
- [internals/biryani-ractor-architecture](../internals/biryani-ractor-architecture.md)

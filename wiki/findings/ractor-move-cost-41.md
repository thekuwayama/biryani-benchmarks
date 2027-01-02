---
date: 2027-01-02
tags: [finding]
---

# `send(obj, move: true)` は、4.1 で 4.0 の約 2〜4 倍の時間がかかる

Ruby 4.1.0 の `Ractor::Port#send(obj, move: true)` と `#receive` は、合計で 4.0.5 の 1.8〜4.0 倍の時間がかかる。
遅くなったのは per-Ractor GC（[PR #18194](https://github.com/ruby/ruby/pull/18194)）が入ったときで、move がヒープの外を経由するようになったためである。
レビュー待ちの [PR #18684](https://github.com/ruby/ruby/pull/18684) が省く処理（作業用の表の確保）は、このとき 2 倍に増えたものである。PR を当てると、増えた時間の 11〜32% が減る。

## 詳細

### 4.0.5 と 4.1.0 の比較

ruby-build で普通にインストールした 2 つの Ruby で測った（send と receive の合計、1 メッセージあたりの µs）。

| 送るもの | 4.0.5 | 4.1.0 | 倍率 |
|---|---|---|---|
| String 1 個 | 0.287 | 0.520 | 1.8 |
| Object 1 個（ivar 3 個） | 0.245 | 0.702 | 2.9 |
| Object + Hash + 文字列 5 個 | 0.818 | 2.178 | 2.7 |
| Array + String 15 個 | 1.209 | 3.062 | 2.5 |
| Array + String 99 個 | 6.185 | 17.159 | 2.8 |
| Array + Object 20 個 | 1.698 | 6.825 | 4.0 |

### 遅くなったのは、per-Ractor GC が入ったとき

同じビルドフラグで、PR #18194 の直前と直後のコミットもビルドして比べた。

| 送るもの | 4.0.5 | 直前 `50745e3e48` | 直後 `4f6c34eea6` | 4.1.0 |
|---|---|---|---|---|
| String 1 個 | 0.248 | 0.254 | **0.580** | 0.703 |
| Object 1 個（ivar 3 個） | 0.258 | 0.256 | **0.735** | 0.803 |
| Object + Hash + 文字列 5 個 | 0.779 | 0.663 | **2.026** | 2.269 |
| Array + String 15 個 | 1.090 | 1.058 | **2.838** | 3.588 |
| Array + String 99 個 | 5.137 | 5.075 | **15.930** | 20.506 |
| Array + Object 20 個 | 1.570 | 1.491 | **5.726** | 6.442 |

- 直前までは 4.0.5 とほぼ同じか、少し速い。直後に 2.3〜3.8 倍になる
- その後 4.1.0 までに、さらに 1.1〜1.3 倍になっている。こちらの原因は調べていない

### 何が変わったか

per-Ractor GC では、Ractor ごとにヒープが分かれる。送っている途中のオブジェクトがどちらのヒープにもあると困るので、4.1 の move は中身をいったんヒープの外（courier）に写す。

```mermaid
flowchart TB
    subgraph v40["4.0: ヒープの中で移す"]
        direction LR
        A1["送る側: たどりながら<br/>新しいスロットに写す<br/>（表を 1 つ作る）"] --> B1["受け取る側:<br/>参照を受け取るだけ"]
    end
    subgraph v41["4.1: ヒープの外を経由する"]
        direction LR
        A2["送る側: 下見<br/>（表を 1 つ作る）"] --> A3["送る側: 書き出し<br/>（表を 1 つ作る）"] --> B2["受け取る側:<br/>オブジェクトを作り直し、<br/>写した領域を解放する"]
    end
    v40 ~~~ v41
```

| | 4.0.5 | 4.1.0 |
|---|---|---|
| 送る側がたどる回数 | 1 回（[`obj_traverse_replace_i`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/ractor.c#L1767)） | 2 回（[`move_preflight`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3239)、[`courier_capture`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L2985)） |
| たどったオブジェクトを記録する表 | 1 つ（[`obj_traverse_replace_rec`](https://github.com/ruby/ruby/blob/64336ffd0ee9e1f4c05891695a3d7b49cb709721/ractor.c#L1737)） | 2 つ（[`rb_ractor_courier_build_move`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3437-L3480)） |
| 受け取る側 | 参照を受け取る | 作り直す（[`rb_ractor_courier_materialize`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3495)）、解放する（[`rb_ractor_courier_free`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3691)） |

受け取る側の違いは、計測にも表れている。4.0.5 の receive は、送るものの大きさによらず約 0.07 µs で終わる。4.1.0 では、String 1 個で 0.21 µs、String 99 個の Array で 5.90 µs と、オブジェクトの数に応じて増える。

この変更と引き換えに、各 Ractor は互いを止めずに GC できるようになった。遅くなることは、設計の時点で分かっている。提案の [Feature #22227](https://bugs.ruby-lang.org/issues/22227) には、ヒープの外を経由するコストが約 8% と書かれ、コピーしない経路が今後の課題に挙がっている。ただし、この 8% は約 6 KB の JSON 文字列を渡してパースする計測（ワーカー 1 つ）での値で、提案の計測に、小さなオブジェクトの組を送るものは含まれていない。同じ計測のワーカー 16 個では、per-Ractor GC のほうが 5.4 倍速い。

### PR #18684 が減らすもの

PR #18684（2026-09-08、2027-01-02 の時点でオープン、レビューなし）は、上の図の「表を 1 つ作る」を省く。表を Ractor ごとに 1 つ残して使い回すので、2 回目以降の送信では表の確保も解放も要らない。

```mermaid
flowchart LR
    S["Ractor に残した表"] -- 取り出す --> A["下見"] -- "消して戻す" --> S
    S -- 取り出す --> B["書き出し"] -- "消して戻す" --> S
```

v4.1.0 にこの PR の差分を当てて測った。

| 送るもの | 4.0.5 | 4.1.0 | 4.1.0 + PR | 増えた時間のうち、減った割合 |
|---|---|---|---|---|
| String 1 個 | 0.248 | 0.703 | 0.556 | 32% |
| Object 1 個（ivar 3 個） | 0.258 | 0.803 | 0.702 | 19% |
| Object + Hash + 文字列 5 個 | 0.779 | 2.269 | 2.111 | 11% |
| Array + String 15 個 | 1.090 | 3.588 | 3.232 | 14% |
| Array + String 99 個 | 5.137 | 20.506 | 17.292 | 21% |
| Array + Object 20 個 | 1.570 | 6.442 | 5.669 | 16% |

- **PR #18684 は、4.1 の遅さの一部に対する改善である。** 表は 4.0 でも送信ごとに 1 つ作っていたので、4.1 で新しく増えたのは 1 つ分になる。PR はこれを両方とも省く
- この位置づけは、上の計測とコードの比較から分かったことである。PR の説明文は master との比較だけを示し、4.0 より遅くなったことには触れていない
- 残りの大部分は、2 回たどること、ヒープの外に写すこと、受け取る側で作り直すことのコストとみられる。PR は receive を変えない

### 測り方

`load/bench_ractor_move.rb`（標準ライブラリも不要）を使い、Ruby を交互に 7 回ずつ（最初の表は 5 回ずつ）実行した中央値をとった。YJIT は使っていない。環境は Lima VM（aarch64、4 CPU）である。

```bash
TOTAL=40000 ruby load/bench_ractor_move.rb 4.0.5=<ruby のパス> 4.1.0=<ruby のパス>
```

- 2 つ目以降の表は、すべて同じフラグの `miniruby` で測った: `--disable-shared --disable-fortify-source --enable-yjit optflags="-O3 -fno-fast-math -mcpu=native" cflags="-mbranch-protection=none -fno-stack-protector"`
- 最初の表とはビルドが違うので、表をまたいで値を比べない。String 1 個の 4.1.0 は、普通のビルドのほうが速い（0.520 と 0.703）。理由は分かっていない
- どの行でも、4.0.5 と 4.1.0 の範囲（最小〜最大）は重ならない

## 関連ページ

- [profile-biryani-0020](profile-biryani-0020.md) — biryani では `Port#send` / `Port#receive` が CPU の約 21%（YJIT ありで約 29%）
- [questions の Q11](../questions/README.md) — `move: true` のコストを減らせるか
- [per-ractor-gc-ractor-churn-cost](per-ractor-gc-ractor-churn-cost.md) — per-Ractor GC のほかのコスト

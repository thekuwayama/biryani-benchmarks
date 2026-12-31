---
date: 2026-05-17
updated: 2027-01-01
tags: [internals]
---

# biryani の Ractor アーキテクチャ

biryani のソースコード（`lib/biryani/server.rb`, `connection.rb`, `stream.rb`, `streams_context.rb`）を調査した結果。

> **2026-10-11 更新（`raw/biryani` を v0.0.12 → v0.0.15 に更新）**: v0.0.14 の `0f28e70`（2026-08-15）で、
> Connection Ractor の待ち受けが **`Ractor.select(@sock, @streams_ctx.tx)` から、単一の `Ractor::Port`（`@port`）に対する `Port#receive` に変わった**。
> recv_loop と Stream Ractor はどちらも同じ `@port` に送り、Connection は先頭のタグ（`:frame` / `:response` / `:eof`）で振り分ける。
> 本ページの記述は v0.0.15 に合わせて更新した。`Ractor.select` を前提とする計測（rperf の `Ractor.select` 33.5% など）は v0.0.12 時点のもの。
>
> **2026-11-03 更新（`raw/biryani` を v0.0.15 → main `7359e96` に更新）**: v0.0.15 以降の main に 2 つの変更が入った（バージョンは 0.0.15 のまま）。
> - `cac9ff9`: IO を Ractor に**コピーではなく move で**渡すようになった（Ruby 4.1 では IO をコピーで渡せないため。→ [findings/ractor-io-copy-regression](../findings/ractor-io-copy-regression.md)）。
>   ベンチマーク用に入れていた IO move シム（`load/ractor_io_move_shim.rb`）と同じ内容なので、シムは削除した
> - `15154b8`: recv_loop が lingering close をするようになった（下記）
>
> **2026-11-04 更新（`raw/biryani` を main `c417f0f` に更新）**: `60df001` で、**peer が接続を閉じたら Connection Ractor が終わる**ようになった。
> それまでは、閉じたストリームも `@streams_ctx` に残るため `@streams_ctx.empty?` が真にならず、peer が切断しても Connection Ractor（と fd）が終わらなかった。
> 1 プロセスで h2load を何度も流す計測では、前の run の Connection Ractor が残り続けていたことになる（→ [findings/per-ractor-gc-ractor-churn-cost](../findings/per-ractor-gc-ractor-churn-cost.md) §3）
>
> **2026-11-08 更新（`raw/biryani` を v0.0.16 `19b40e0` に更新）**: Ractor の構造は変わらない。変わったのは次の 3 点。
> - peer の切断による例外（`IOError` / `SystemCallError`、`PEER_CLOSED_ERRORS`）を Ractor の外に漏らさない。`Frame.read` は `ECONNRESET` などを EOF として扱い、`serve` / `Server` / recv_loop の close も例外を握りつぶす
> - recv_loop の受信処理を `Connection.recv_frames` と `Connection.linger` に切り出した（下記）
> - `handle_response` は、RST_STREAM などで閉じたストリームにはレスポンスを送らない。HPACK のデコードエラーは `COMPRESSION_ERROR` の接続エラーになる
>
> **2026-12-27 更新（`raw/biryani` を v0.0.18 `0a94fcc` に更新）**: Ractor に関わる変更は 1 点。
> - `c7627c0`（v0.0.17）: **Stream Ractor を、ストリームを開いた時点ではなく、リクエストが完成した時点（`StreamContext#<<`）で作る**ようになった（下記）。
>   完成しなかったストリームの Ractor が残らなくなり、エラー時に Stream Ractor を終わらせるための `nil` も送らなくなった
> - ほかに、`Response#fields` が `Hash<String, Array<String>>` に統一された（v0.0.18、`7634968`。ハンドラは `res.fields['content-type'] = ['text/plain']` のように配列で渡す）。
>   HPACK では、peer の `SETTINGS_HEADER_TABLE_SIZE` を encoder に適用するようになった
>
> **2026-12-31 更新（`raw/biryani` を v0.0.19 `2f4d1ec` に更新）**: 既定の Ractor の構造は変わらない。下のコード例は v0.0.18 のもの。
> - `Server.new(proc, stream_workers: N)` で、Stream Ractor の代わりに N 個のワーカー（`Stream::Pool`）がハンドラを実行する。ワーカーはランダムに選ばれる
> - `max_connections: N` で、Connection Ractor も N 個のワーカー（`Connection::Pool`）になり、同時接続数が N に制限される。recv_loop の Ractor は接続ごとに作られる
> - 接続ごとに `TCP_NODELAY` を設定する
> - 終了済みのストリームに届いた PRIORITY / WINDOW_UPDATE / RST_STREAM を無視する
>
> **2026-12-31 更新（`raw/biryani` を main `cb553b3` に更新）**: Ractor の構造は変わらない。
> - 応答の HEADERS と DATA を 1 回の `io.write` にまとめる（`send_headers` / `send_data` は、バイナリを返す `headers_binaries` / `data_binaries` に変わった）
> - `Request` は `uri` を持たず、`scheme` / `authority` / `path` / `query` を持つ
> - ハンドラが `StandardError` 以外の例外を上げても、ワーカーが終了せず 500 を返す
>
> **2027-01-01 更新（`raw/biryani` を main `86b6838`、`69a6f3b`、`2ccaca8`、`74c71ed`、v0.0.20 `a233eca` の順に更新）**: Ractor の構造は変わらない。
> - `StreamsContext` は、アクティブなストリームの数や閉じたストリームの ID を、全ストリームの走査ではなく、状態が変わったとき（`track_state`）に更新する
> - ストリーム宛ての未知の種類のフレームを無視する。ヘッダーブロックの途中で CONTINUATION 以外のフレームが届いたら、接続エラー（`PROTOCOL_ERROR`）にする

## Ractor の構造

```
Server#run（ループ）
  └─ TCP接続ごとに Ractor.new → Connection Ractor
       ├─ recv_loop Ractor（フレーム受信専用）
       │    └─ 共有 Ractor::Port (@port) に [:frame, obj] / :eof を送信
       └─ ストリームごとに Stream Ractor（リクエスト処理）
            └─ 同じ @port に [:response, res, stream_id] を送信

  Connection Ractor は select_loop で @port.receive し、タグで振り分ける
  （v0.0.12 までは @sock と @tx の 2 ポートを Ractor.select で待っていた）
```

### Server（`server.rb`）

```ruby
def run(socket)
  loop do
    io = socket.accept
    r = Ractor.new(@proc) do |proc|
      io_ = Ractor.receive
      conn = Connection.new(proc)
      conn.serve(io_)
    ensure
      io_&.close
    end
    r.send(io, move: true)
  end
end
```

TCP 接続を `accept` するたびに 1 つの Ractor を生成する。この Ractor が接続の全ライフサイクルを担う。
accept した IO は、生成した Ractor に `send(io, move: true)` で渡す（v0.0.15 までは `Ractor.new(socket.accept, @proc)` でコピーしていた）。

### Connection（`connection.rb`）

接続を受けた Ractor は内部でさらに 2 種類の並行処理を持つ：

**recv_loop** — フレーム受信専用の Ractor を 1 つ追加生成（v0.0.16）：
```ruby
def recv_loop(io)          # serve から recv_loop(io.clone) で呼ばれる
  r = Ractor.new(@port) do |port_|
    io_ = Ractor.receive
    Connection.recv_frames(io_, port_)
  ensure
    Biryani.ignore_peer_closed { io_&.close }
  end
  r.send(io, move: true)
end

def self.recv_frames(io, port)
  loop do
    obj = Frame.read(io)               # peer の切断（ECONNRESET など）は nil = EOF
    break if obj.nil?

    port.send([:frame, obj], move: true)
  rescue Ractor::ClosedError
    return linger(io)                  # Connection が先に終わった
  end

  port.send(:eof, move: true)
rescue Ractor::ClosedError
  # peer が閉じた後に Connection も終わっていた
end

# Lingering close
def self.linger(io)
  Timeout.timeout(LINGER_TIMEOUT) do   # LINGER_TIMEOUT = 5
    loop { io.readpartial(16_384) }
  end
rescue *PEER_CLOSED_ERRORS, Timeout::Error
end
```

**lingering close**（main `15154b8`、v0.0.16 で `linger` に切り出し）: Connection Ractor が先に終わると `@port` が閉じ、`port.send` が `Ractor::ClosedError` を投げる。
v0.0.16 では `loop` の中でこれを捕まえて `linger` に進む（`15154b8` では、`Ractor::ClosedError` が `StopIteration` のサブクラスなので `loop` が黙って抜けることを利用していた）。
`linger` は相手が閉じるまで（最大 5 秒）受信データを読み捨ててから close する。未読データを残して close すると RST が飛ぶので、それを避けるためである。
Ruby 4.1.0 同梱の timeout は、状態を Ractor ごとに持つ（[`Timeout::State.instance`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/lib/timeout.rb#L66-L74)（`lib/timeout.rb:66`）が `Ractor.store_if_absent` を使う）。
そのため lingering に入った recv_loop Ractor では、`Timeout.timeout` がその Ractor 用のタイムアウトスレッドを 1 つ作る。
h2load のように `-c` 本の接続を最後まで使い回す負荷では、lingering に入るのは終了時の各接続 1 回だけで、スループットへの影響は小さいはず（未計測）。

**select_loop** — 単一の `@port` から `Port#receive` で受け取り、タグで振り分ける（v0.0.14 以降）：
```ruby
def select_loop(io)
  loop do
    # EOF の後に進めるのは、ハンドラのレスポンス待ち（half_closed_remote）のストリームだけ
    break if closed? || (@recv_done && @streams_ctx.none_half_closed_remote?)

    case @port.receive
    in :eof
      @recv_done = true
    in [:frame, obj]
      recv_dispatch(io, obj)                # 受信フレームを処理
    in [:response, res, stream_id]
      handle_response(io, res, stream_id)   # ストリームからのレスポンスを送信
    end
  end
end
```

終了条件（main `60df001` 以降）: GOAWAY などで閉じたとき、または EOF を受け取った後にレスポンス待ちのストリームがなくなったとき。
v0.0.15〜`7359e96` は `break if @recv_done && @streams_ctx.empty?` だったが、閉じたストリームも `@streams_ctx` に残るので、peer が切断しても終わらなかった。

受信フレームとレスポンスが 1 本のポートに FIFO で並ぶので、到着順に処理される。
C 実装の側では `ractor_selector__wait`（毎 wakeup で全ポートを走査）を通らなくなり、
通常の `Port#receive`（[`ractor_receive`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L1546)（`ractor_sync.c:1546`）→ `ractor_wait_receive`）で待つ形になる（[ractor-select-implementation](ractor-select-implementation.md) の議論は v0.0.12 向け）。

### Stream（`stream.rb`）

HTTP/2 のストリームごとに 1 つの Ractor を生成する（v0.0.18）：

```ruby
def initialize(tx, stream_id, proc)
  @rx = Ractor.new(tx, stream_id, proc) do |tx, stream_id, proc|
    req = Ractor.recv
    res = HTTP::Response.default
    begin
      proc.call(req, res)
      res.validate
    rescue StandardError => e
      res = HTTP::Response.internal_server_error
    end
    begin
      tx.send([:response, res, stream_id], move: true)
    rescue Ractor::ClosedError
      # Connection がすでに終わっていたら、レスポンスは捨てる（main 60df001 以降）
    end
  end
end

# streams_context.rb — リクエストが完成したときに呼ばれる
def <<(req)
  Stream.new(@tx, @stream_id, @proc).rx.send(req, move: true)
end
```

v0.0.16 までは `StreamContext#initialize`（ストリームを開いた時点）で Ractor を作り、リクエストの完成を `Ractor.recv` で待っていた。
v0.0.17 以降は END_STREAM まで受け取ってリクエストを組み立てた後に作る。ボディの受信中のストリームは Ractor を持たない。
h2load の GET のように HEADERS だけで完成するリクエストでは、作るタイミングも同時 Ractor 数もほとんど変わらない。

この Ractor は：
1. `Ractor.recv` でリクエストを受け取る
2. ユーザー定義の proc を実行
3. Connection と共有する `Ractor::Port`（`tx` = Connection の `@port`）でレスポンスを送信。Connection が先に終わっていれば捨てる
4. 終了（プールなし、1リクエスト1生成）

## 同時 Ractor 数の計算

| ソース | 数 |
|--------|-----|
| Connection Ractor | 接続数 = c |
| recv_loop Ractor | 接続数 = c |
| Stream Ractor | 接続数 × ストリーム数 = c × m |
| **合計** | **c × (m + 2)** |

ベースライン（`-c50 -m100`）では最大 **50 × 102 = 5,100 Ractor（= OS スレッド）** が同時に存在する。
main `15154b8` 以降は、Connection Ractor が終わった後も recv_loop Ractor が lingering close で最大 5 秒残ることがある。

## FlameGraph との対応

| FlameGraph の観察 | アーキテクチャ的な説明 |
|-------------------|----------------------|
| `thread_create_core` 7% | ストリームごとに Ractor を生成し、そのたびにスタックを確保・初期化する。プールなし |
| `nt_alloc_stack` 5% | Ractor ごとのスタック確保コスト（上の `thread_create_core` に含まれる） |
| `do_futex` / `futex_wake` 計 ~16% | ブロッキング I/O（`IO#read`）による dedicated SNT の `cond_signal` / `cond_wait`（M:N スケジューラの `cond.readyq`）。詳細は [findings/futex-mn-scheduler-dedicated-nt](../findings/futex-mn-scheduler-dedicated-nt.md) |
| GC ~11% | ストリームごとにオブジェクトが生成・破棄されるため |

## 設計上のトレードオフ

**シンプルさを優先した設計**: ストリームごとに Ractor を生成することで、各ストリームの処理が独立する。Ractor 間のデータ共有は最小限（`Ractor.make_shareable` で定数のみ共有）で、Ractor の安全性モデルを素直に使っている。

**パフォーマンス上の制約**: Ractor は OS スレッドにマッピングされるため、高並列時はスレッド生成コストと同期オーバーヘッドが大きくなる。Ractor プールを実装すれば生成コストを削減できるが、設計が複雑になる。

## 次に調べると良いこと

- `Ractor::Port` の内部実装（ruby/ruby の `ractor.c`）— futex の使われ方
- Ractor プールを実装した場合のスループット・レイテンシへの影響
- ~~`Ractor.select` が複数 Port を待つ際のスケジューリング挙動~~ → v0.0.14 で単一ポートの `Port#receive` に変わった。単一ポートに集約したことで、rperf の wall time 内訳（旧 `Ractor.select` 33.5%）がどう変わるか

## 関連ページ

- [source-reading-guide](../source-reading-guide.md) — ソースコード読み方ガイド
- [findings/flamegraph-baseline-cpu-profile](../findings/flamegraph-baseline-cpu-profile.md)
- [findings/latency-stream-multiplexing](../findings/latency-stream-multiplexing.md)
- [scenarios/baseline-default](../scenarios/baseline-default.md)

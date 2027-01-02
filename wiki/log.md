# Log

セッションの時系列記録（追記専用）。

---

## [2027-01-02] finding | 4.1 の `move: true` が 4.0 より遅い

- `findings/ractor-move-cost-41.md`（新規）。`send(move: true)` と `receive` の合計は、4.1.0 で 4.0.5 の 1.8〜4.0 倍。PR #18194（per-Ractor GC）の直前と直後をビルドして、そこで遅くなったことを確かめた
- 作業用の表を使い回す PR #18684（レビュー待ち）を 4.1.0 に当てると、増えた時間の 11〜32% が減る → Q11 を更新
- `load/bench_ractor_move.rb` を追加した

---

## [2027-01-01] profile | biryani v0.0.20 の CPU / wall time を取り直し

- `findings/profile-biryani-0020.md`（新規）。プールありでは `Port#send` / `Port#receive` が CPU の約 21%、YJIT ありで約 29% を占める → Q11 を追加
- これまでの perf（`--call-graph dwarf`）は、PAC のためにスタックが途中で切れ、inclusive の比率が過小だった。v0.0.18 も `--call-graph fp` で取り直し、`profile-ruby-410` に訂正を付けた。ベンチマークのスキルの手順も fp に変えた
- 既定の構成が #107 と #106 で速くなったのは、グローバル GC の CPU 時間が減ったためだと確認した
- `load/profile_rperf.rb` をプール（`BIRYANI_STREAM_POOL`）に対応させた

---

## [2027-01-01] maintenance | biryani を v0.0.20 に更新

- `raw/biryani` を v0.0.20（`a233eca`）に更新した。計測済みの `74c71ed` との差は `version.rb` だけなので、測り直していない
- `scenarios/biryani-main-74c71ed.md` を `scenarios/biryani-0020-yjit.md` に改名した

---

## [2027-01-01] benchmark | biryani main `74c71ed` を計測

- `raw/biryani` を main `74c71ed`（v0.0.19 から 61 コミット先）に更新し、全条件を測り直した。`scenarios/biryani-main-2ccaca8.md` を `scenarios/biryani-main-74c71ed.md` に改名し、値を置き換えた
- `stream_workers: 4, max_connections: 32` + YJIT の定常状態で 51,854 → 109,245 req/s（v0.0.19 の約 2.1 倍）。失敗は 0 件。#108〜#110 ではスループットは変わらない
- #110 はレスポンスヘッダの検査の改善で、ヘッダを付けないこのベンチマークには現れない。`validate` 単体では、ヘッダ 8 個で 13.8 → 4.3 µs（YJIT ありは 12.6 → 2.5 µs）

---

## [2027-01-01] benchmark | biryani main `2ccaca8` を計測

- `raw/biryani` を main `2ccaca8`（v0.0.19 から 52 コミット先）に更新し、全条件を測り直した。`scenarios/biryani-main-69a6f3b.md` を `scenarios/biryani-main-2ccaca8.md` に改名し、値を置き換えた
- `stream_workers: 4, max_connections: 32` + YJIT の定常状態で 51,896 → 106,961 req/s（v0.0.19 の約 2.1 倍）。失敗は 0 件
- 文字列リテラルの凍結（#107、#106）で、main が眠ったままの既定の構成が約 26% 速くなった（8,091 → 10,160 req/s）。main を起こす場合やプールありでは数 % しか変わらない。理由は未確認

---

## [2027-01-01] benchmark | biryani main `69a6f3b` を計測

- `raw/biryani` を main `69a6f3b`（v0.0.19 から 48 コミット先）に更新し、全条件を測り直した。`scenarios/biryani-main-86b6838.md` を `scenarios/biryani-main-69a6f3b.md` に改名し、値を置き換えた
- `stream_workers: 4` + YJIT の定常状態で 51,371 → 102,594 req/s（v0.0.19 の約 2 倍）。失敗は 0 件
- HPACK の静的テーブルを Hash で検索する #104 で、YJIT ありは約 7% 上がった
- 最初の計測は、同じ VM で動いていた別の perf 計測と重なって値が約半分になったので、捨ててやり直した

---

## [2027-01-01] benchmark | biryani main `86b6838` を計測

- `raw/biryani` を main `86b6838`（v0.0.19 から 44 コミット先）に更新し、全条件を測り直した。`scenarios/biryani-main-cb553b3.md` を `scenarios/biryani-main-86b6838.md` に改名し、値を置き換えた
- `stream_workers: 4` + YJIT の定常状態で 51,866 → 95,944 req/s（v0.0.19 比 +85%）。失敗は 0 件
- ストリームの全走査をやめた #101 で約 11〜13% 上がった。#99 の約 5% の低下は、YJIT ありでも確認できた

---

## [2026-12-31] benchmark | biryani main `cb553b3` を計測

- `raw/biryani` を main `cb553b3`（v0.0.19 から 33 コミット先）に更新し、v0.0.19 と交互に測った → `scenarios/biryani-main-cb553b3.md`（新規）
- `stream_workers: 4` + YJIT の定常状態で 52,006 → 86,734 req/s（+67%）。既定の構成では 2〜20%。失敗は 0 件
- PR ごとに測ると、#91〜#95 で速くなり、ヘッダの検査を足した #99 で約 5% 下がっていた

---

## [2026-12-31] benchmark | biryani v0.0.19 を YJIT ありで計測

- YJIT 入りの Ruby 4.1.0 を別にビルドし（`4.1.0-yjit`）、`load/bench_yjit.rb` で v0.0.18 と v0.0.19 を比べた → `scenarios/biryani-0019-yjit.md`（新規）
- `stream_workers: 4` の定常状態で 41,355 → 52,423 req/s（YJIT で約 27%）。既定の構成では約 3%。200 万件流しても速度は落ちず、失敗は 0 件
- v0.0.18 + シムとの差は `TCP_NODELAY` で説明できた。過去のプールの計測値は遅延 ACK で頭打ちになっていたので、該当ページに追記した
- `raw/biryani` を v0.0.19 `2f4d1ec` に更新した。`Biryani::Stream` が module になり `load/ractor_pool_shim.rb` は読み込めなくなったので削除し、`bench_compare_rubies.rb` と `server_c25_m50.rb` は組み込みの `stream_workers` を使うようにした

---

## [2026-12-29] finding | biryani に TCP_NODELAY の設定がなく、`-m1` で約 40 ms 待つ

- HEADERS と DATA を別々に `write` するため、DATA が Nagle アルゴリズムと遅延 ACK で約 40 ms 止まる。tcpdump で確かめた → `findings/tcp-nodelay-delayed-ack.md`（新規）
- `TCP_NODELAY` を付けると、`-c25 -m1` は 563 → 6,143 req/s、`-c25 -m50` は 5,292 → 5,988 req/s
- `scenarios/sweep-m-parameter.md` の `-m1` の説明（直列化ボトルネック）を訂正した
- 次のステップ: biryani の `Server#run` で `TCP_NODELAY` を設定する

---

## [2026-12-28] contribution | 孤児 objspace の問題を上流に報告

- [Bug #22839](https://bugs.ruby-lang.org/issues/22839) として報告された（提出は人間が行った）
- 報告の準備で、`Ractor#join` では直らず `Ractor#value` でだけ避けられることが分かった。finding と contribution の「join されずに終わった」という記述を直した
- biryani の README と同じ、main が `accept` で待つ構成でも起きることを確かめた（50,000 リクエストで 50,050 個、RSS 671 MB）
- 次のステップ: 返信を待つ

---

## [2026-12-28] finding | 孤児 objspace がたまることを、最小再現で直接確かめる

- これまで内部の件数は biryani でしか数えておらず、手順も残していなかった。biryani なしの最小版で、gdb（件数）と bpftrace（ジョブの実行）を取り直した。main が待ったままだと 50,000 個中 49,612 個が吸収待ちで、依頼 49,621 回に対してジョブの実行は join が戻った後の 1 回だけ。main を起こすと吸収待ちは 0
- `findings/orphan-objspace-main-blocked.md` を、課題（図）→ 証拠（グラフ・測り方）→ 原因の順に組み替えた
- master の先頭 `a95e14bac8` でも再現した

---

## [2026-12-28] contribution | 孤児 objspace の直し方を 2 案試す

- 吸収を main に限っている理由を調べた。ヒープの統合は main に依存せず（`Ractor#value` はどの Ractor でも吸収する）、依存しているのは pin の引き継ぎと「main は必ず生きている」ことだけ。`zombie_objspaces` のコメントは「多くても数十エントリ」と想定していた（実測 50,101）
- v4.1.0 の実験ビルドで、main を起こす案（wake）と、見つけた Ractor が吸収する案（driver）を比べた。biryani `-n50000` は 7,368 → 15,957 / 15,922 req/s、RSS は 658 → 142 / 153 MB。400,000 個でも RSS は頭打ち → `contributions/orphan-objspace-main-blocked.md`
- 次のステップ: master の先頭のビルドで再現を確かめ、報告するかどうかを人間が判断する

---

## [2026-12-28] finding | Q9 解決 — 4.0.5 では終了した Ractor のページが空きリストに戻らない

- 4.0.5 の GC は、Ractor 10 個ごとに 1 回の `newobj` の minor GC だった。`gc_ractor_newobj_cache_clear` がページを `free_pages` に戻さないため、終了した Ractor が借りていたページは次の GC まで使えない → `findings/ractor-exit-free-page-leak.md`（新規）
- futex の多くは、GC が張るバリアへの参加から来ていた（`perf --call-graph fp` で呼び出し元を特定。これまでの dwarf ではスタックが切れていた）
- ページを戻す修正で、biryani `-c25 -m50 -n30000` は 10,260 → 16,634 req/s（4 回平均）。プール 8 では変わらない。4.1.0 には該当のコードがない → `contributions/ractor-cache-free-page-relink.md`（新規）
- 再現スクリプト `load/repro_ractor_free_page_leak.rb` を追加
- 修正は上流に提案しない。4.0 系の Ractor は実験的機能で、4.1 以降は該当のコードがないため、候補はクローズとした
- 次のステップ: `contributions/orphan-objspace-main-blocked.md` に戻り、objspace の吸収を main Ractor に限っている理由を調べる

---

## [2026-12-28] maintenance | IO のコピー不可の issue 候補をクローズ

- `contributions/ractor-io-copy-regression.md` をクローズした。`db143863e8`（Bug #22804）が IO のコピーで `Ractor::Error` になることをテストで固定しており、ドキュメントも IO を「move できるもの」としているため、上流の仕様と判断した
- NEWS に非互換の記載がない点は残るが、4.1.0 はリリース済みで、単独で issue にする価値は小さい
- 残る issue 候補は `contributions/orphan-objspace-main-blocked.md`

---

## [2026-12-27] finding | 4.1.0 の FlameGraph と rperf — main Ractor が眠っていると objspace がたまる

- Ruby 4.1.0 + biryani v0.0.18、`-c25 -m50 -n50000` で perf（`-F 499`）と rperf を取り直した。対照として 4.0.5、4.1.0 のプール 8、4.1.0 で main Ractor を起こす条件も取った → `findings/profile-ruby-410.md`（新規）
- CPU: futex 20.9%（4.0.5）→ 3.9%、GC 13.6% → 28.8%、page fault 1.9% → 9.9%。wall: `IO#read` 約 48% は変わらず、`IO#write` 14.8% → 2.9%。4.1.0 の rperf はタイマーのサンプルがほとんど取れず、CPU を使うメソッドの比率は当てにならない
- **`-n10000` では 4.0.5 より速い 4.1.0 が、`-n50000` では遅いと分かった**（6,922 vs 9,159 req/s。RSS は 80,000 件で 1 GB）。原因は、終了した Ractor の objspace を吸収するジョブが main Ractor でしか走らず、依頼が main を起こさないこと。
  main を 10 ms ごとに起こすと 15,178 req/s になる。gdb で数えた滞留は 50,101 個（起こした場合は 1,782 個）→ `findings/orphan-objspace-main-blocked.md`（新規）、`contributions/orphan-objspace-main-blocked.md`（新規、issue 候補）
- biryani なしの再現スクリプト `load/repro_orphan_objspace_main_blocked.rb` を追加。計測スクリプトに `MAIN_WAKE`（main を起こす間隔）を、`profile_rperf.rb` に `N` を追加
- **Q5 を訂正**: `thread_create_core` は SNT の補充ではなく、Ractor ごとのスタックの確保と初期化だった（`clone3` は 50,000 リクエストで 4.0.5 が 20 回、4.1.0 が 497〜985 回、CPU 0.3% 以下）。「~10%」は二重計上。→ SNT 補充の候補と Q6 をクローズ
- 次のステップ: 吸収を main に限っている理由を調べ、しきい値を超えたら main を起こす変更を実験ビルドで試す

---

## [2026-12-27] maintenance | Ruby 4.1.0 正式版・biryani v0.0.18 に更新

- `.ruby-version` を 4.1.0-preview1 → **4.1.0**（`149c31e378`、2026-12-25）に、`raw/ruby-src` を v4.1.0 に更新した。Lima VM の ruby-build を更新してビルドした。`Gemfile.lock` の bundler は 4.1.0.beta3 → 4.1.4（4.1.0 の同梱版。4.0.5 にも入れた）
- `raw/biryani` を v0.0.16 `19b40e0` → **v0.0.18 `0a94fcc`** に更新した。Ractor に関わる変更は、Stream Ractor をリクエストの完成時に作るようになったこと（`c7627c0`）。`nil` を送らなくなったので、`load/ractor_pool_shim.rb` の `nil` の処理を削除した
- preview1 → 4.1.0 は 3,224 コミットで、Ractor・スケジューラ・GC のファイルも変わっている。permalink は `git diff` で行の対応を求めて移行し、中身が変わった関数は範囲を確認し直した。
  上流で解決した Q10 の 2 ページだけは、preview1 の permalink を残した → 変更点は `internals/upstream-scheduler-changes-2026.md`
- 計測（`-c25 -m50`、3 回平均）: プールなし 4.0.5 8,886 / preview1 3,123 / **4.1.0 10,992 req/s**、プール 4 は 17,232 / 21,296 / 21,249。最大 RSS（プールなし）は約 70 MB / 2.1 GB / **約 190 MB** → `scenarios/ruby-410-release.md`（新規）
- **Q10 のクラッシュは直った**: PR ruby/ruby#19734 が `8bf6b129d3` としてマージされた（11-09 に試した版とは別の方法）。`rake load` は 30 回とも成功、1 行の再現も 5 回とも成功 → 候補をクローズ
- **absorb の O(N²)** はコードには残るが、4.1.0 では遅さが再現しない → 候補を「調査中」に戻した
- IO のコピー不可は 4.1.0 でも同じで、NEWS にも記載がない
- 動作確認（4.1.0）: `server_c25_m50`（プールなし・プール 4）・`bench_c`・`bench_m`・`bench_ruby_max_cpu`・`bench_cpu_bound`・`profile_rperf`・`rake load` はすべて全件成功した（`bench_c` の `-c1` / `-c5` は以前と同じく h2load が起動しない）
- 次のステップ: 4.1.0 で `-c25 -m50` の FlameGraph と rperf を取り直す（CPU / wall time の内訳は 4.0.x のまま。SNT 補充の条件変更 `8bc77c0e18` の効果も見られる）

---

## [2026-11-09] finding | Q10 解決 — グローバル GC と重なって major GC が minor GC になる

- 11-03 に取っていたコアダンプと計装ビルド（Lima VM の `4.1.0-preview1-hptrace`）の結果を、まだ wiki に書いていなかったので読み直した。
  落ちた objspace は、最後の GC が minor（`latest_gc_info = 0x100`）、`need_major_gc = MAJOR_BY_OLDGEN` で、12 ヒープ中 11 個が 1 ページ。唯一のページが `pooled_pages` に入ったままで、`free_pages` は NULL だった
- ソースで経路を特定した。`heap_prepare` の 2 回目の `gc_start` がグローバル GC に進み、VM ロックを待つ間に別の Ractor のグローバル GC が走ると、`need_major_gc` が消されたまま local GC にフォールスルーし、minor GC になる。
  minor GC は sweep の最初に `free_pages` を捨て、ページを再び pool に入れ、`MAJOR_BY_OLDGEN` を立て直す → `rb_bug`
- 計装ビルドの `gc_start` に、フォールスルーのトレースと、環境変数で切り替える修正 2 つ（案 A: 待つ間に別のグローバル GC が走ったら local GC をしない / PR ruby/ruby#19734 の変更）を入れた。`rake load` の結果:
  - 修正なし: 20 回中 5 回クラッシュ。グローバル GC と重なった major 分岐 7 回がすべてクラッシュし、重ならなかった 1,064 回はすべて成功
  - 案 A: 20 回中 0 回（重なり 2 回とも成功）。PR #19734 の変更: 20 回中 0 回（重なり 1 回、pool を戻して成功）
- 上流 master `2cd57fe63d`（2026-11-08）も同じコード。PR #19734（eightbitraptor、2026-11-05、Open）は同じ最終状態を `GC.stress` で起こすもので、グローバル GC との重なりには触れていない。
  PR の 1 行の再現は preview1 で 5 回中 5 回落ち、PR の変更で 5 回とも通り、案 A だけでは 5 回とも落ちた
- biryani なしの最小再現は作れなかった。未コミットの `load/repro_heap_prepare_pooled.rb` は major 分岐に入るが、グローバル GC と重ならない（worker 50 / 200 で 0 回）
- 記録先: `findings/gc-cannot-create-page-after-major-gc.md`（全面的に更新）、`contributions/heap-prepare-pooled-page-global-gc.md`（新規）、Q10、status、contributions/README
- 次のステップ: biryani なしの最小再現（若い Ractor が初めて `MAJOR_BY_OLDGEN` を立てる瞬間に、グローバル GC の取り合いを起こす）。PR #19734 にコメントするかは人間が判断する

---

## [2026-11-08] maintenance | raw/biryani を v0.0.16 19b40e0 に更新

- `raw/biryani` を main `c417f0f` → v0.0.16 `19b40e0` に更新した（`Gemfile.lock` も 0.0.16 に）。Ractor の構造は変わらない。主な変更:
  - #78: peer の切断による例外（`IOError` / `SystemCallError`）を Ractor の外に漏らさない。`Frame.read` は `ECONNRESET` などを EOF として扱う。recv_loop の受信処理を `recv_frames` と `linger` に切り出した
  - #77: HPACK のデコードエラーを `COMPRESSION_ERROR` の接続エラーにする
  - #76: 閉じたストリームにはレスポンスを送らない
- `Stream#initialize` のシグネチャは変わっていないので、`load/ractor_pool_shim.rb` はそのまま動く
- 動作確認（4.1.0-preview1）: `rake load` は全件成功。`server_c25_m50` はプールなし 3,470 req/s、プール 4 で 21,616 req/s（いずれも 10,000 件すべて成功、各 1 回）
- 次のステップ: Q10

---

## [2026-11-04] benchmark | bench_c / bench_m を run ごとにサーバーを起動し直す形に

- 1 プロセスで全 run を流すと、4.1.0-preview1 では run ごとに RSS が積み上がり、8 GiB の VM でも `bench_m` の `-m100` で OOM になっていた。
  `bench_compare_rubies` と同じく、run ごとにサーバーを fork・exec し、終わったら止める形にした。各 run の結果が、前の run のメモリや実行の順番に左右されなくなる
- 4.1.0-preview1（biryani `c417f0f`、8 GiB）で、`bench_c`（`-c10`〜`-c100`）と `bench_m`（`-m1`〜`-m100`）は全件成功した。最大 RSS は 2.4 GB / 2.3 GB（1 回の run のサーバー）
- `bench_c` の `-c1` / `-c5` は、`-t10` が `-c` より大きいので h2load が起動しないまま（以前からの問題）
- 次のステップ: Q10

---

## [2026-11-04] maintenance | raw/biryani を main c417f0f に更新（peer 切断で Connection 終了）

- `raw/biryani` を main `7359e96` → `c417f0f` に更新した。`60df001` で、peer が接続を閉じたら Connection Ractor が終わるようになった。
  それまでは閉じたストリームが `@streams_ctx` に残り、peer が切断しても Connection Ractor と fd が残っていた。あわせて、Stream は Connection が終わっていたらレスポンスを捨てる（`rescue Ractor::ClosedError`）
- `load/ractor_pool_shim.rb` のワーカーにも同じ `rescue Ractor::ClosedError` を入れた。`Ractor::ClosedError` は `StopIteration` のサブクラスなので、捕まえないと `loop` を抜けてワーカーが止まる
- 動作確認（8 GiB の VM）: `server_c25_m50`（4.1.0-preview1・4.0.5）、プール 4（同）、`rake load` は全件成功。各 run の後に Connection Ractor が残らないことを `Ractor.count` で確かめた
- run を重ねたときの RSS を取り直した。4.0.5 は増え方が小さくなった（8 回で 239 → 151 MB）が、4.1.0-preview1 は 745 → 2,548 MB と増え続けた。11-03 に書いた「頭打ちに向かう」は言い過ぎだったので訂正した → `findings/per-ractor-gc-ractor-churn-cost.md` §3
- `bench_m` は 8 GiB でも最後の `-m100` の run で OOM になる（`c417f0f` で 3 回中 3 回、`7359e96` で 3 回中 1 回）。`bench_c` は通る
- 次のステップ: `bench_c` / `bench_m` を run ごとにサーバーを起動し直す形にするか、VM のメモリをさらに増やすかを決める（ユーザー判断待ち）。その後は Q10

---

## [2026-11-03] maintenance | Lima VM のメモリを 8 GiB に（4.1.0-preview1 の OOM 対策）

- 4.1.0-preview1 で `bench_c` / `bench_m` が OOM で kill される件を調べた。1 プロセスで `h2load -n5000 -c25 -m50` を 8 回続けて流すと、RSS は 840 → 2,296 MB と増えるが、増分は小さくなっていき頭打ちに向かった（4.0.5 は 87 → 239 MB）
- Lima VM のメモリを 4 GiB → **8 GiB** にした（`limactl edit lima --memory 8`、リポジトリの `lima.yaml` も 8GiB に）。CPU は 4 のまま。**これより前の計測はすべて 4 GB の VM**
- 8 GiB で `bench_c` / `bench_m` は全件成功した。最大 RSS は 4.7 GB / 5.1 GB → `findings/per-ractor-gc-ractor-churn-cost.md` §3 に追記
- `[BUG] cannot create a new page after major GC` は 8 GiB でも 8 回目に再現した（Ractor 数 219、バックトレースは 4 GB のときと同じ）。4.0.5 は 10 回とも成功。メモリ不足ではないことが確定した → `findings/gc-cannot-create-page-after-major-gc.md` に追記
- 次のステップ: 変わらず Q10（`heap_prepare` の rb_bug の最小再現と経路の特定）

---

## [2026-11-03] maintenance | biryani main・Ruby 4.1.0-preview1・raw/ruby-src preview1 に更新

- `raw/biryani` を v0.0.15（`7535a4b`）→ main `7359e96`（2026-11-03）に更新した。`cac9ff9` で IO を Ractor に move で渡すようになり、`15154b8` で recv_loop が lingering close をするようになった（バージョンは 0.0.15 のまま）
  - IO move シム（`load/ractor_io_move_shim.rb`、`BIRYANI_IO_MOVE_SHIM`）は biryani 本体と同じ内容になったので削除した。読み込むと lingering close が消えてしまうため
- `.ruby-version` を 4.0.5 → **4.1.0-preview1** にした。Lima VM の ruby-build を更新してビルドした（configure・`-O3 -ggdb3` は 4.0.5 と同じ。違いは `--disable-install-doc` の有無だけ）
  - Gemfile.lock の `BUNDLED WITH` を 4.0.7 → 4.1.0.beta3 にした。bundler 4.0.7 は、Ruby 4.1 の pathname に `Pathname::SEPARATOR_PAT` がないため `bundle install` で落ちる。4.1.0.beta3 は 4.0.5 でも動く
  - `Ractor.new(socket)` で IO をコピーしていた load スクリプト 5 本（`bench_c` / `bench_m` / `bench_cpu_bound` / `bench_ruby_max_cpu` / `server_spec`）を move で渡す形にした
- `raw/ruby-src` を master `17aeb89200` → **v4.1.0-preview1（`2d08b5f42f`）**に更新した。間は 36 コミットで、Ractor・スケジューラ・GC 関連のファイルには差分がない。そのため、permalink（113 件）はハッシュだけを置き換えた。CLAUDE.md の基準コミットも更新した
- IO のコピー不可は preview1 にそのまま入り、NEWS にも載っていない → findings / contributions の `ractor-io-copy-regression` に追記
- 動作確認（4.1.0-preview1）: `server_c25_m50`・`bench_ruby_max_cpu`・`bench_cpu_bound`・`bench_compare_rubies`（毎回サーバーを起動し直すもの）は全件成功した。4.0.5 では `server_c25_m50`・`bench_c`（下記の `-c1` / `-c5` を除く）とも全件成功した
- **問題 1（OOM）**: 1 プロセスで run を続けて流す `bench_c` / `bench_m` は、4.1.0-preview1 では RSS 3.6 GB で OOM killer に kill される。`server_c25_m50` の最大 RSS は preview1 2.20 GB / master 2.20 GB / 4.0.5 96 MB で、biryani の更新では変わっていない → `findings/per-ractor-gc-ractor-churn-cost.md` §3 に追記
- **問題 2（クラッシュ）**: `bundle exec rake load`（`-c50 -m100`）が、10 回中 2 回 `[BUG] cannot create a new page after major GC` で落ちた。OOM ではなく、objspace の `allocatable_bytes` が 0 のまま残っている → `findings/gc-cannot-create-page-after-major-gc.md`（新規）、Q10、contributions/README の「調査中」に追加
- 今回の変更とは関係なく、以前からある問題: `bench_c` の `-c1` / `-c5` は `-t10` が `-c` より大きいので h2load が起動しない。`.rubocop.yml` が `raw/` を除外していないため、`bundle exec rubocop` が `raw/ruby-src` 全体を走査し、6 分以上かかった（途中で止めた）
- 次のステップ: Q10。biryani なしの最小再現を作り、`heap_prepare` に入った時点の `allocatable_bytes`・`empty_pages_count`・直前の GC の種類を調べる。上流 master の先頭でも起きるかも確かめる

---

## [2026-10-11] benchmark | Stream Ractor のプール化（4.0.5 / master）

- `load/ractor_pool_shim.rb` を追加。biryani の Stream Ractor を、使い回すワーカーのプールに実行時に差し替える（`raw/biryani` は変更しない）
- プール 4 で、4.0.5 は 7,735 → 18,641 req/s（約 2.4 倍）、master は 2,959 → 20,754 req/s（約 7 倍）。**master が 4.0.5 を上回った**。`-n50000` でも master 21,762 vs 4.0.5 20,660 req/s で、master は sd が 4 ms と小さい
- master の objspace 生成・retire GC・absorb は 10,000 回強 → 約 60 回、最大 RSS は 2.2 GB → 55 MB
- Q3 の「プールの効果は限定的」という予想は外れた（Ractor の生成・終了に伴う GC と futex を見落としていた）。Q9（4.0.5 でも Ractor の使い捨てが重い理由）を追加
- 次のステップ: Q9。4.0.5 で Ractor の生成・終了が GC（10 個ごとに 1 回）と futex を誘発する原因をソースで追う。ruby/ruby 側で減らせれば、使い捨て型の Ractor 全般が速くなる

---

## [2026-10-11] review | wiki 整合性チェック

- lychee: 相対リンクと GitHub 以外の外部リンクはエラー 0。GitHub の permalink 95 件は、ファイルの存在と行番号の範囲をローカルで確認した（GitHub へのアクセスはレート制限で 503 になるため）
- index.md: 最終更新日・Q6 の状態・Q1〜Q8 の範囲を更新。クローズ済みの `snt-keep-seconds-enable` を「クローズ済み」に移し、`source-reading-guide` と `contributions/README` を特殊ページに追加。sweep-ruby-max-cpu の「PR 効果確認」を訂正（4.0.5 に e98f95b4fd は入っていない）
- status.md: アーキテクチャ図を biryani v0.0.15（単一ポート）に更新。Wall time / CPU の内訳に、計測した Ruby と biryani のバージョンを明記し、4.0.5 + 0.0.15 と master の内訳を追記。master は「そのままでは動かない、シムで動かすと約 43%」の順に整理。`default_max_cpu` の説明を「論理 CPU 数、4.0.7 まで未含」に訂正
- `Ractor.select` 33.5% に触れる findings 3 ページと Q1 に、biryani v0.0.12 時点の計測である旨の注記を追加

---

## [2026-10-11] benchmark | Ruby 4.0.5 vs master 17aeb89200（biryani 0.0.15）

- master `17aeb89200` を Lima VM でビルド（4.0.5 と同じ configure）。biryani 0.0.15 で `-c25 -m50` を比較した
- **master では IO を Ractor にコピーで渡せない**（courier 化で `#clone` 経路がなくなった）。biryani 0.0.15 はそのままでは 1 リクエストも処理できないので、IO を move で渡すシム（`load/ractor_io_move_shim.rb`）を両方の Ruby に入れて比較した → `findings/ractor-io-copy-regression.md`
- **スループット**: 4.0.5 約 8,000 req/s に対し、master 約 3,400 req/s（約 43%）。最大 RSS は 106 MB → 2.2 GB。perf の 512 MB バッファと合わせて VM が OOM になった
- **原因**: per-Ractor GC で、Ractor ごとに objspace 生成（ページ約 3 枚）・retire GC（full GC）・absorb が走る（uprobe で 10,000 リクエスト ≈ 各 10,000 回）
- **`objspace_absorb` の O(N²)**: free page チェーンの末尾探索（`gc/default/default.c:10069`）が absorb のサンプルの 99.6%。O(src) に直した実験ビルドで、Ractor 逐次生成が 2.7 倍速く、biryani の終了処理が 6 s → 0.5 s になった（スループットは変わらない）→ `contributions/objspace-absorb-free-pages-tail.md`
- 4.0.5 では biryani 0.0.12 → 0.0.15 で +10%（7,464 → 8,238 req/s）
- Q8 を一部解決に更新。rperf は今回取っていない
- ベンチマーク関連: Gemfile.lock を biryani 0.0.15 に更新し、`load/bench_compare_rubies.rb` を追加した。`load/server_c25_m50.rb` と `load/profile_rperf.rb` は master でも動くよう、TCPServer を Ractor 内で開く形にした
- 次のステップ: retire GC と heap 初期化の Ractor ごとのコストを減らせるか調べる（`RUBY_GC_RACTOR_HEAP_INIT_BYTES`、retire GC を省ける条件）。あわせて、Stream Ractor のプール化で回避できるかを biryani 側で試す

---

## [2026-10-11] maintenance | raw/biryani を v0.0.15 に更新

- `raw/biryani` を v0.0.12（`8753e5a`）→ v0.0.15（`7535a4b`、2026-09-30）に更新
- **Ractor 構成の変更**: v0.0.14 の `0f28e70` で、Connection Ractor の待ち受けが `Ractor.select(@sock, @streams_ctx.tx)` から単一の共有 `Ractor::Port`（`@port`）の `Port#receive` に変わった。recv_loop は `[:frame, obj]` / `:eof` を、Stream Ractor は `[:response, res, stream_id]` を同じポートに送る
- このため rperf の `Ractor.select` 33.5% や `ractor_selector__wait` の全ポート走査に関する分析は v0.0.12 時点のものになった。`internals/biryani-ractor-architecture.md` を v0.0.15 に合わせて更新
- その他: `DataBuffer#take!` のアロケーション削減、HPACK/PADDED のリファクタ、SETTINGS 関連の修正、`.ruby-version` を 4.0.7 に
- Q7 の biryani 行番号（`frame.rb` / `connection.rb`）を v0.0.15 に更新
- 次のステップ: Ruby 4.0.5 + biryani 0.0.15 でベースラインを取り直し、master `17aeb89200` + biryani 0.0.15 と比較する（Ruby と biryani を同時に変えないため）

---

## [2026-10-11] maintenance | raw/ruby-src を master 17aeb89200 に更新・上流変更の取り込み

- `raw/ruby-src` を `e98f95b4fd`（2026-06-06）→ master `17aeb89200`（2026-10-10、約 3,600 コミット）に更新
- **スケジューラが作り直された**（`90e729c9bc`）: `thread_pthread.c` のスケジューラ本体が `thread_sched.c`（POSIX/Windows 共通）へ移り、`thread_pthread_mn.c` は `thread_sched_mn.c` に改名された
- **wiki の候補が上流で解決**: SNT retire（`43793ca21a`）、retire 時の nt 解放（`dce74ebf04`）、`SNT_KEEP_SECONDS` 削除（`1da2eea37c`）→ `contributions/snt-keep-seconds-enable` をクローズ。上流は wiki 案になかった `sigaltstack` の無効化まで入れており、`SNT_KEEP_SECONDS` がそのままでは期限の再計算で機能しない点も指摘していた
- `timer_th.waiting` の O(n) 挿入はタイマーホイール化で解決（`168eada435`）。M:N の I/O 待ちは `EPOLLONESHOT` 化（`ce15950f56`）
- per-Ractor GC が入った（`5dd63db8ea`）→ Q8「使い捨て Ractor の回収は STW を誘発するか」を追加
- `internals/upstream-scheduler-changes-2026.md` を新設。`source-reading-guide.md` を新しいファイル構成で書き直し
- 現行ページの permalink は `17aeb89200` に移行した。クローズ済み・解決済みなど歴史的な記述のページは `e98f95b4fd` のまま残し、冒頭に注記を入れた（CLAUDE.md に例外規約を追加）
- 次のステップ: master `17aeb89200` を Lima VM でビルドし、`-c25 -m50` の h2load + FlameGraph を取り直す。4.0.2 と比べて `thread_create_core` ~10% / futex ~11% / GC ~8% がどう変わったかを確認する（`/biryani-benchmark`）

---

## [2026-08-01] question | Q7 追加 — biryani ノンブロッキング化の実測は未着手

- Q2（ノンブロッキング化で epoll パスに乗れるか）は分岐ロジックからの推論であり、実測は未実施だったため Q7 として切り出した
- 具体的な変更案（`server.rb:10-15` に `io.nonblock = true`、`frame.rb`/`connection.rb` の read/write を `read_nonblock`/`write_nonblock` + リトライに書き換え）を明記
- 次のステップ: 実験ブランチで書き換えて `-c25 -m50` FlameGraph を再取得し `thread_create_core` の変化を確認（`/biryani-benchmark` 領域、未着手）

---

## [2026-08-01] internals | Q2 解答 — ノンブロッキング I/O 化で M:N スケジューラの epoll パスに乗れるか

- `thread.c` の `rb_thread_io_blocking_call` / `thread_io_mn_schedulable` を精査。M:N スケジューラの epoll 待ちパス（`thread_sched_wait_events`、thread_pthread_mn.c）に入るのは `read(2)` が `EAGAIN` を返したときだけと判明
- biryani（`raw/biryani/lib/biryani/server.rb`）はブロッキングソケットのまま `IO#read` しており、`EAGAIN` が発生しないため epoll パスは一度も使われず、毎回 `native_thread_dedicated_inc`（dedicated SNT 取得）を経由している
- ノンブロッキング化（`read_nonblock` + `wait_readable`）すれば dedicated SNT を経由しなくなり、`thread_create_core ~10%`（SNT 補充コスト）を構造的に低減できる可能性がある。ただし biryani（アプリケーションレベル）の書き換えであり、ruby/ruby 本体の変更ではない。実測は未実施
- `wiki/internals/nonblocking-io-mn-scheduler-path.md` を新設、Q2 をクローズ
- 次の実験候補: biryani をノンブロッキング化した実験ブランチで `-c25 -m50` FlameGraph を再取得し `thread_create_core` の変化を実測する（`/biryani-benchmark` 領域）

---

## [2026-06-13] internals | SNT_KEEP_SECONDS 無効の根本原因判明 — nt クリーンアップ未実装

- `nt_start` タイムアウト終了時に `nt` 構造体・`nt_context`・`altstack` が一切解放されないことを確認
- `rb_threadptr_sched_free`（:2417）に「**TODO: how to free nt and nt->altstack?**」が残存（ko1 が認識済み）
- `native_thread_destroy_atfork`（:1880）に正しいクリーンアップ手順がある → 修正案は 2〜3 行
- PR 候補: `nt_start` に cleanup 追加 → `SNT_KEEP_SECONDS` 有効化の 2 段階
- `wiki/contributions/snt-keep-seconds-enable.md` を新設

---

## [2026-06-13] benchmark | Ruby 4.0.5 での RUBY_MAX_CPU スイープ

- Ruby 4.0.5（revision 64336ffd0e、2026-05-20）をインストール
- `e98f95b4fd` は 2026-06-06 マージのため 4.0.5 には**未含**。unset は旧来の `default_max_cpu = 8`
- unset: 7,464 req/s（4.0.2 比 +4.3%）— PR 効果ではなく 4.0.5 の他の改善によるもの
- ピーク: cpu=2（8,456 req/s）— 4.0.2 では cpu=4 がピーク。4.0.5 内の他のスケジューラ変更の影響か

---

## [2026-06-13] maintenance | submodule 更新・wiki 行番号修正・PR マージ済み更新

- `raw/ruby-src` を v4.0.2 → commit `e98f95b4fd`（Use nprocessors as default_max_cpu for M:N scheduler）に更新
- wiki 全体の GitHub permalink 行番号を新コミットの実際の行番号に修正（thread_pthread.c: +7〜+72、ractor_sync.c: -14〜-27 等）
- `ractor_waiter` 構造体参照を `ractor_sync.c:860` → `ractor_core.h:118` に更新（c104ede546 で移転済み）
- `contributions/default-max-cpu-cpu-count.md`: status を「提出済み」→「マージ済み（e98f95b4fd）」に更新
- index.md・status.md・contributions/README.md 等、全 wiki の「提出済み」表記を「マージ済み」に統一
- lychee リンクチェック: 247 URL すべて OK

---

## [2026-05-27] review | wiki 整合性修正・用語集追加

- `ractor-sync-wakeup.md`: biryani の `Ractor.select` は常に 2 ポート（`@sock` + `@streams_ctx.tx`）と修正。「52 ポート」は誤り（`@streams_ctx.tx` は全 Stream が共有する単一 Port）
- `biryani-ractor-architecture.md`: futex ~16% の説明を正確な真因（ブロッキング I/O → dedicated SNT の cond_signal/wait）に更新
- `source-reading-guide.md`: SNT / DNT / GRQ / max_cpu / SNT_KEEP_SECONDS 等 11 用語の用語集を追加

---

## [2026-05-27] internals | ソースコード読み方ガイドを追加

wiki を読んだ後に実際のソースを読む際の入り口として、推奨読書順・関数名・行番号をまとめたページを新設。
`ractor_core.h` → `ractor.c` → `ractor_sync.c` → `thread_pthread.c` → `thread_pthread_mn.c` の順が理解しやすい。

---

## [2026-05-24] internals | Ractor-local GC の現状調査（Ruby 4.0.2）
ko1 RubyKaigi 2025 "Toward Ractor Local GC" をベースにソース調査。
`_ractor_belonging_id`（RACTOR_CHECK_MODE 専用）と `rb_ractor_newobj_cache_t`（TLAB）は存在するが、
GC 本体は `gc_enter_event_start` → `rb_gc_vm_barrier()` で全 Ractor STW のまま。
Ractor-local GC は Ruby 4.0.2 未実装。copy 渡しの「ローカル GC で回収できる」は将来の方向性として正しいが現時点では未達。

---

## [2026-05-24] finding | SNT_KEEP_SECONDS = 0 — SNT プールが実行時に縮小しない（Q6 調査中）

`default_max_cpu` と同じ commit（be1bbd5b7, ko1）で導入された 3 つの `#ifndef` 定数のうち、
`SNT_KEEP_SECONDS = 0` と `MINIMUM_SNT = 0` が手つかずと判明。
`SNT_KEEP_SECONDS > 0` にするとアイドル SNT がタイムアウト終了する仕組みがすでに実装済みだが無効化。
`max_cpu`（上限・成長制御） ← 対応済み、`SNT_KEEP_SECONDS`（縮小速度） ← 未解決の非対称構造を確認。
次の実験: `SNT_KEEP_SECONDS = 5` でコンパイルした Ruby での FlameGraph 取得。

---

## [2026-05-23] contribution | default_max_cpu PR 提出
`default_max_cpu` を物理 CPU 数にする PR を ruby/ruby に提出。

---

## [2026-05-23] benchmark | RUBY_MAX_CPU 未設定の挙動確認
`bench_ruby_max_cpu.rb` に `nil`（未設定）ケースを追加して再実行。未設定（7,155 req/s）と =8（7,479 req/s）の差は 4% で、run-to-run ノイズ（=8 が回間で 9% 変動）の範囲内。コードパス（`default_max_cpu = 8` → `vm->ractor.sched.max_cpu = 8`）を実測で確認。未設定と明示的 =8 は同等の挙動。

---

## [2026-05-23] benchmark | CPU バウンドベンチマーク完了 — default_max_cpu PR 根拠確定
整数演算 50k iters/req のハンドラで RUBY_MAX_CPU スイープ。cpu=4（物理コア数）が 1,317 req/s でピーク。cpu=8（現デフォルト）は 1,244 req/s（-5.5%）。I/O バウンド（+3.1%）より差が大きい。両ワークロードで物理コア数が最適と確認。PR 提出の根拠が揃った。

## [2026-05-23] contribution | default_max_cpu PR 調査完了
git shallow を 2023-01-01 以降まで拡張し `git log -S "TODO: CPU num"` を実行。TODO は ko1（Koichi Sasada）が M:N 初回実装時（commit be1bbd5b7, 2023-04-10）に自分で書いたと判明。2年以上放置。sysconf は thread_pthread_mn.c で既に使用済み。guard パターンは ext/etc/etc.c が先例。実装方針確定。残作業: CPU バウンドベンチマーク + PR 提出。

## [2026-05-23] finding | Q3 解決 — Ractor プールは可能だが thread_create_core への効果は限定的
ループ型 Ractor プールは実装可能。idle Ractor は M:N スケジューラが SNT を解放するため占有しない。ただし thread_create_core ~10% の原因は IO#read → native_thread_dedicated_inc → snt_cnt-- の連鎖であり、Stream Ractor.new を減らしても補充頻度は変わらない。GC 軽減への寄与は軽微（未定量）。

## [2026-05-23] internals | Ractor.select の C 実装を完全解明
`ractor_selector__wait`（ractor_sync.c:1420）は毎 wakeup で全ポートを `ractor_try_receive` でポール → メッセージなければ `ractor_wait_receive` → `rb_ractor_sched_wait`（thread_pthread.c:1330）で M:N スケジューラに入る。Linux 版と Win32 版で実装が異なる（`#ifdef RUBY_THREAD_PTHREAD_H`）。

## [2026-05-23] finding | rperf の計測モデル — 並行（各 Ractor 独立）vs 並列（実時間）
rperf は各 Ractor の視点で wall time をサンプリングする。IO#read と Ractor.select は同じ実時間に別 Ractor で起きるため合算できない。rperf は「各 Ractor が何をしているか」、perf は「システム全体のボトルネック」に向く。

## [2026-05-23] finding | Q1 解決 — Ractor.select 33.5% はブロッキング I/O との並行待機
select_loop の `Ractor.select` 33.5% wall time は、recv_loop の `IO#read` がブロックしている間の並行待機が主因。2つの Ractor が独立して wall time を消費するため重複してカウントされる。Stream Ractor のレスポンス待機は trivial ハンドラのため寄与微小。構造的必然であり ruby/ruby への直接的な PR 候補にはならない。

---

## [2026-05-17] benchmark | RUBY_MAX_CPU スイープ（-c25 -m50）
物理コア数（4）でピーク 8,456 req/s。デフォルト(8)より+3%。16以上で急落(-18%/-43%)。thread_pthread.c:1735 に "TODO: CPU num?" コメント発見。

## [2026-05-17] contribution | default-max-cpu-cpu-count PR 候補登録
default_max_cpu=8 を sysconf(_SC_NPROCESSORS_ONLN) に変更する PR 候補。TODO コメントが開発者の意図を示す。次ステップは git log で意図確認 + CPU バウンドワークロードでの追加ベンチマーク。

## [2026-05-17] internals | SNT ライフサイクルと補充ロジック（Q5 解決）
`thread_create_core` ~10% = SNT プール補充コスト。IO#read → dedicated_inc → snt_cnt 減少 → タイマー or Ractor 生成で pthread_create。MINIMUM_SNT=0、max_cpu=8 の条件下で biryani の高 I/O 頻度が連続補充を引き起こす。

## [2026-05-17] contribution | snt-replenishment-overhead 候補登録
SNT 補充の頻繁な pthread_create（CPU ~10%）を削減する Issue 候補。改善アイデア3案（ヒステリシス・max_cpu 増加・ノンブロッキング I/O）。次ステップは RUBY_MAX_CPU を変えた実測。

## [2026-05-17] internals | pthread wakeup パスの正確な解明
`ractor_sync.c` の `rb_ractor_sched_wakeup` with `pthread_cond_broadcast` は `#else // win32` ブロック内。**Linux (pthread) では走らない**。pthread 版は `thread_pthread.c:1428` で `r_th` を M:N スケジューラ経由で起こす（`thread_sched_to_ready_common` → `rb_native_cond_signal`）。

## [2026-05-17] finding | futex 11% の真因は M:N スケジューラの dedicated NT
biryani の `IO#read` (47.9%) はブロッキング I/O → 各スレッドが dedicated SNT を取得 → I/O 完了時に `rb_native_cond_signal(&th->nt->cond.readyq)` で起こす。FlameGraph の futex ~11% はここが出所。Ractor send ではない。

## [2026-05-17] contribution | cond-signal-vs-broadcast をクローズ
前提誤り：broadcast は Win32 ブロック内のみ。Linux では関係なし。PR 候補をクローズ。

---

## [2026-05-17] meta | ゴール再定義
ruby/ruby Ractor へのコントリビュートを目標に設定。wiki に questions/ と contributions/ を追加。5ステップのサイクル（ソースリーディング→ベンチマーク→プロファイラ→テストシナリオ→議論）を設計。

## [2026-05-17] profile | rperf-wall-c25-m50
rperf wall モード。IO#read 47.9%、Ractor.select 33.5%、IO#write 14.6%、Ractor.new 0.0%。biryani は I/O バウンドと判明。

## [2026-05-17] profile | c25-m50-vs-baseline
-c25 -m50 FlameGraph。Ractor 生成 ~10%（baseline 比 ▼44%）、futex ~11%（▼31%）、vm_exec_core ~14%（▲40%）。Ractor 数削減で有効仕事の割合が増加。

## [2026-05-17] benchmark | sweep-c-parameter
-c=10〜100 スイープ（-m50 固定）。ピークは c=25 の 7,695 req/s（全体最高）。c=50 より 13% 高スループット・レイテンシ 2.5× 低。最適 Ractor 数は 1,000〜1,500 と推測。

## [2026-05-17] benchmark | sweep-m-parameter
-m=1〜100 スイープ（-c50 固定）。ピークは m=50 の 6,183 req/s。m=100 で逆に低下（オーバーサブスクリプション）。レイテンシは m に線形比例（m=1: 43ms → m=100: 718ms）。

## [2026-05-17] internals | ractor-port-implementation
ractor_sync.c 調査。recv_queue 二段キュー設計を解明。1送信 = 1 pthread_cond_broadcast = 1 futex syscall → FlameGraph の 16% の直接原因を確認。

## [2026-05-17] internals | ractor-architecture
biryani ソース調査。接続ごと + recv_loop + ストリームごとに Ractor 生成（プールなし）。-c50 -m100 で最大 5,100 Ractor = FlameGraph のスレッド生成 12% + futex 16% の直接原因。

## [2026-05-17] profile | baseline-default
perf + FlameGraph。Ractor 生成 ~12%、futex 同期 ~16%、GC ~11%、unknown 28%。スレッド生成と同期オーバーヘッドが主要ボトルネック。

## [2026-05-17] benchmark | baseline-default
4,981 req/s（-n10000 -c50 -m100 -t10）。全リクエスト成功。レイテンシ 866ms mean / sd 240ms — ストリーム多重化によるキューイング遅延を仮説。

## [2026-05-17] internals | M:N スレッドスケジューラの発見
「1 Ractor = 1 OS スレッド」は誤りと判明。Ruby 3.3 以降、非 main Ractor は M:N スケジューラを使用（デフォルト有効）。M Ruby スレッドを N OS スレッド（デフォルト N=8）で処理。biryani の 1,300 Ractors ≠ 1,300 OS threads。FlameGraph の thread_create_core の解釈が要再調査。

## [2026-05-17] internals | ractor-overview
Ractor 全体像ページを新設。OS スレッドマッピング（1 Ractor=1 pthread）・ライフサイクル（created/running/blocking/terminated）・共有モデル（copy/move/shareable）・Ruby 4.0 Port API・エラー体系・パフォーマンス特性を整理。

## [2026-05-17] internals | ractor-sync-wakeup
ractor_sync.c の wakeup パスを精査。発見3件: (A) rb_ractor_sched_wakeup が th 引数を無視して常に broadcast (B) ractor_wakeup_all がウェイター N 人に N 回 broadcast (C) Ractor.select が毎 wakeup で全ポートをポーリング。Q4 を PR 候補に昇格。

## [2026-05-17] contribution | cond-signal-vs-broadcast 候補登録
rb_ractor_sched_wakeup: broadcast → signal（1行変更）。th 引数が未使用・1 Ractor=1 スレッド・rb_native_cond_signal は既存 API。次ステップは ruby を patch して実測。

## [2026-05-17] meta | LLM Wiki 3レイヤー整理
raw/（Raw Sources）・CLAUDE.md（Schema）・wiki/（Compiled Wiki）の3層に整理。output/ を raw/ に改名、CLAUDE.md をプロジェクトルートに新設。

## [2026-05-27] internals | timer-waiting-list-sort
`timer_th.waiting` の O(n) ソート挿入 TODO を調査。I/O 待機（タイムアウトなし）は O(1) パス、Thread.sleep や IO#wait+timeout のみ O(n) パスを通る。biryani の IO#read / IO#write / Ractor.select はすべて O(1) パス。SNT_KEEP_SECONDS の idle 待機も direct `native_cond_timedwait` で `timer_th.waiting` に入らない。biryani 由来の根拠データが取れないため SNT 補充系より優先度低と判断。

---

## [2026-05-17] setup | Wiki 初期化

wiki/ ディレクトリを初期化した。index.md / status.md / log.md と scenarios/ findings/ internals/ ディレクトリを作成。

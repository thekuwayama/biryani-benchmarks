---
date: 2026-10-11
updated: 2026-12-28
type: issue
status: クローズ
---

# master で IO を Ractor にコピーで渡せなくなった（4.0.x では動く）

> **2026-12-28 クローズ（上流の仕様）**: IO をコピーで渡せないのは、4.1.0 では意図された挙動と判断した。
> - `db143863e8`（Bug #22804）は、dump フックの返り値に入った IO のコピーを `Ractor::Error` にし、それを確かめるテスト（[`test_copying_io_inside_hook_payload_raises`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/test/ruby/test_ractor.rb#L1679)）を追加した
> - `doc/language/ractor.md` も `#clone` の説明をやめ、IO を「move できるもの」として挙げている（[L336](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/doc/language/ractor.md#L336)）
> - 回避策は `move: true` で、biryani は `cac9ff9` で対応済み
>
> NEWS に非互換の記載がないことは変わらないが、4.1.0 はリリース済みで、これだけを issue にする価値は小さい。以下は当時の記述。

> **2026-11-03 追記**: この挙動は **Ruby 4.1.0-preview1 にそのまま入った**（Lima VM で確認）。preview1 の NEWS にも記載がない。
> biryani は main `cac9ff9` で IO を move で渡すように直したので、biryani への実害はなくなった。
> 一方で、IO をコピーで渡している他のライブラリは 4.1 で同じように壊れる。4.1.0 のリリース前に、意図的かどうか（NEWS に載せるべきか）を確かめる価値は増している。

> **2026-12-27 追記**: **4.1.0 正式版にもそのまま入り、NEWS にも記載がない**。`db143863e8`（Bug #22804）は IO をコピーしない前提の修正で、上流はこの挙動を仕様として扱っているように読める。
> 残る価値は「4.0 からの非互換として NEWS / ドキュメントに書く」という提案で、IO のコピーを復活させる提案は見込みが薄い。

## 問題・提案

Ruby 4.0.x では `Ractor.new(io)` / `port.send(io)`（コピー）で IO を Ractor に渡せた（`#clone` で fd が dup される）。
master `17aeb89200` では `Ractor::Error: can not copy TCPServer object.` になる。
NEWS に記載がなく、テストもないため、per-Ractor GC に伴うコピー経路の作り直し（courier 化）で生じた**意図しない挙動変化**の可能性がある。

issue として確認したいこと:

1. 意図的な変更か。意図的なら NEWS（Compatibility issues）に載せ、「IO は `move: true` で渡す」と案内すべきではないか
2. 意図しない変更なら、IO のコピー（fd の dup）を courier で扱えるようにする

## 根拠（ベンチマーク・プロファイラ結果へのリンク）

- 再現コードと原因: [findings/ractor-io-copy-regression](../findings/ractor-io-copy-regression.md)
- 実害の例: biryani 0.0.15（`server.rb` の `Ractor.new(socket.accept, @proc)`、`connection.rb` の `Ractor.new(io, @port)`）が master で 1 リクエストも処理できない（biryani main `cac9ff9` で move に変更済み）

## 関連する ruby/ruby のコード

| ファイル | 行 | 内容 |
|----------|---|------|
| [`ractor.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor.c#L3342) | 3342 | `copy_courier_supported_p`: hook のない T_FILE は `default:` で false |
| [`ractor_sync.c`](https://github.com/ruby/ruby/blob/149c31e378308005379fb8ccaf649426ebb7a5e1/ractor_sync.c#L1113-L1136) | 1113-1136 | `ractor_prepare_payload`: courier に載らなければ `can not copy` |
| `ractor.c`（`e98f95b4fd`） | — | 旧実装の `copy_enter` → `ractor_obj_clone`（IO は `#clone` で fd を dup） |

関連コミット: `d549b394dc`（2026-08-01、per-Ractor GC 本体。コピーが `#clone` から native copier + Marshal に変わり、ここで IO が運べなくなった）、`cd2ea9df6c` / `68447b1559`（courier 化）、`dea2cdac07`（Marshal フォールバック削除）

## 次のステップ

1. 変化を起こしたコミットをビルドして確かめる（コード上は `d549b394dc` で壊れている。その直前と直後で `Ractor.new(io)` を試す）
2. bugs.ruby-lang.org と [Feature #22227](https://redmine.ruby-lang.org/issues/22227) で既出かを確認する（2026-10-11 時点では、#22227 の議論に IO のコピーへの言及はなかった）
3. ~~意図的な変更なら、biryani 側で IO を move で渡すよう直す~~ → 意図の確認を待たずに、biryani main `cac9ff9` で move に変更した（2026-11-03）

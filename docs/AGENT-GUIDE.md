# AI エージェント向け: Adv Pilot に手順を渡す書き方

作成日: 2026-12-13

Adv Pilot は、iPhone の画面を iPhone の中だけで読み取り、Cardputer（Bluetooth のマウス・キーボード）で
その iPhone を操作するアプリです。エージェントは **手順（plan）** を文字で渡します。Adv Pilot は 1 手ずつ
画面で確かめながら実行し、結果を一語で返します。画面の内容はエージェントには返りません。

## エージェントに渡す説明文（そのまま貼れます）

```
You can operate the user's iPhone through "Adv Pilot". You cannot see the screen; Adv Pilot checks every step on
the screen for you and answers only: verified / not_verified / blocked.

Reply with exactly one plan in this format (one step per line, or separated by ";"):

ADVPILOT 1
OPEN Settings | 設定
TAP Battery | バッテリー
SEE Low Power Mode | 低電力モード
END

Steps
- HOME                 go to the Home Screen
- OPEN <app name>      open an app by name (found through search). The first name written in ASCII letters is typed.
- TAP <label>          click the control that shows exactly this text (at least 2 characters)
- SEE <label>          check that this text is on the screen now; name something that only shows once the step
                       before it has worked (a title or row of the new page, not the row that was tapped)
- BACK                 go back one screen
- SCROLL DOWN | UP     move a list by about half a screen
- WAIT <seconds>       0.2 to 5
- TYPE <text> / ENTER  ASCII only

Rules
- Labels are the words shown on the phone, in the phone's display language. Give alternatives with " | " (up to 4),
  for example the English and Japanese names.
- At most 16 steps, labels up to 40 characters, no ";" or "|" inside a label.
- TAP only works on text that is spelled out on the screen. Icons without text cannot be clicked.
- If a label is not on the current screen, Adv Pilot looks further down and up the page by itself. In the
  Settings app it also goes back up to three screens; in other apps write BACK yourself when it is needed.
- Do not include sending, sharing, replying, buying, paying, installing, deleting, resetting, signing out,
  allowing/agreeing/confirming (also a bare "OK", "Yes" or "Get"), calling or passwords, neither as a label to
  TAP nor as a name to OPEN, unless the user asked for exactly that. Adv Pilot does not refuse such plans.
- After TAP, BACK, SCROLL, TYPE or ENTER a plan must go on to a SEE. A plan that ends without one is answered
  not_verified, because nothing showed that the last step did anything.
```

## 書式の決まり

| 項目 | 決まり |
|---|---|
| 1 行目 | `ADVPILOT 1` |
| 最終行 | `END` |
| 区切り | 改行または `;`。行頭の `1.` などの番号と、コードブロックの囲みの行は無視 |
| 手順の数 | 1〜16 |
| 言い換え | ` | ` 区切りで 1〜4 個、各 1〜40 文字（`TAP` は 2 文字以上）。`"Battery"` のように `"` で囲んで書いてもよい（囲みは外す） |
| `OPEN` | ASCII の英数字を含む最初の名前から英数字だけを取り出して検索に打つ（`App Store` → `AppStore`） |
| `WAIT` | 0.2〜5 秒 |
| `TYPE` | 表示可能な ASCII 1〜48 文字。前後の `"` は外す |

## 返る結果

| 結果 | 意味 |
|---|---|
| `verified` | 全部の手順を画面で確かめながら終え、最後の操作の結果も `SEE` で確かめた |
| `not_verified` | 途中で確かめられず止めた（押していない・結果が見えない・操作しても画面が変わらない）、または最後の操作のあとに `SEE` が無い |
| `blocked` | 実行しなかった（空の手順・待機していない・期限切れ・書式の誤り） |

## 例

設定のバッテリー画面を開く:

```
ADVPILOT 1; OPEN Settings | 設定; TAP Battery | バッテリー; SEE Low Power Mode | 低電力モード; END
```

設定 → 一般 → 情報 を開いて、1 つ戻る:

```
ADVPILOT 1
OPEN Settings
TAP General | 一般
TAP About | 情報
SEE Model Name | 機種名
BACK
SEE About | 情報
END
```

## 結果の確かめ方（SEE）の決まり

- `SEE` は、止まった画面に、その文字がつづりどおりに出ている時だけ通ります。
- `TAP`・`BACK`・`SCROLL`・`TYPE`・`ENTER` のあとの `SEE` は、「操作の前の画面のまま」では通りません。
  前と同じ場所にある同じ文字は、画面が大きく変わっていない限り数えません（押したのに何も起きなかった時に、
  押した行そのものを見て「確認済み」にしないため）。新しい画面の題や行の名前を書いてください。
- 画面の上の端に出る通知（バナー）の文字は、下の画面が変わっていなければ数えません。

## 押さない文字（TAP の対象にも、OPEN の名前にもしない語）

> 2026-12-14 時点のアプリは、この判定をしていません（`Sources/Core/PilotPlan.swift` の `SafetyPolicy` の一覧が空）。
> 下の一覧は、エージェント側で避ける語の目安です。アプリ側で断る仕組みを戻すかは未定です。

delete, erase, remove, reset, wipe, restore, forget, purchase, buy, pay, checkout, check out, order, subscribe,
unsubscribe, subscription, upgrade, renew, redeem, donate, transfer, withdraw, send, resend, submit, post, share,
reply, call, sign out, log out, password, passcode, install, uninstall, confirm, agree, accept, allow, trust,
削除, 消去, リセット, 初期化, 復元, 解除, 購入, 支払, 決済, 課金, チャージ, 注文, 予約, 申し込, 申込, 寄付, 解約,
退会, 入手, 振込, 送金, 送信, 送る, 再送, 転送, 投稿, 共有, 返信, 発信, サインアウト, ログアウト, パスワード,
パスコード, インストール, 認証, 同意, 承諾, 許可, 承認, 信頼, 確定, 登録

英単語は単語単位で判定します（`Sender` や `Display` は対象外、`Apple Pay` は対象）。日本語は字間の空白を無視します
（`送　信` も対象）。`Logout` / `Signout` のように詰めた書き方も対象です。

次の語は、ラベル全体がその語だけの時に押しません: `Get`、`OK`、`Yes`、`はい`（`Get Started` などは押せます）。

画面の側でも同じ判定をします。読み取りの別の候補がこれらの語になる行（`Sender` と書いた手順に対して、画面が
`Send` とも読める時）や、これらの語を含むボタンの一部（`Delete` の下に折り返した `Account`）は押しません。

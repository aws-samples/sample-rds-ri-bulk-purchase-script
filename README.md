# RDS Reserved Instance 一括購入スクリプト

AWS CloudShell で RDS/Aurora の Reserved Instance を確認、一括購入するスクリプトです。

## 前提条件

- AWS CloudShell 環境（AWS CLI v2）
- RDS Reserved Instance 購入権限を持つ IAM ロール（[必要な IAM 権限](#必要な-iam-権限)を参照）
- `jq` コマンド（CloudShell にプリインストール済み）

## 使用方法

### 1. 入力ファイルの準備

CSV形式で購入情報を記載します。

```csv
region,db_type,instance_class,engine,multi_az,quantity,duration,payment_option
ap-northeast-1,RDS,db.t3.medium,mysql,yes,2,1,No Upfront
ap-northeast-1,Aurora,db.r5.large,aurora-mysql,no,3,3,No Upfront
```

**フィールド説明:**
- `region`: ap-northeast-1 または ap-northeast-3 のみ
- `db_type`: RDS または Aurora
- `instance_class`: db.xxx.xxx 形式
- `engine`: 以下のいずれか
  - OSS系: aurora-mysql, aurora-postgresql, mysql, postgresql, mariadb
  - Oracle: oracle-se2, oracle-se2-byol, oracle-ee-byol（Oracle EE は BYOL のみ）
  - SQL Server: sqlserver-ee, sqlserver-se, sqlserver-web（ライセンス込みのみ）
  - Db2: db2-ae, db2-ae-byol, db2-se, db2-se-byol
  - ※ SQL Server Express (sqlserver-ex) と RDS Custom (custom-*) は本スクリプトの対象外です（RI 非対応ではなく、東京リージョンなどでは RI が提供されています。購入する場合はマネジメントコンソール等をご利用ください）
- `multi_az`: yes または no（RDS では必須。Aurora の場合は無視、空欄も可）
- `quantity`: 購入数量（上限: 50）
- `duration`: 1 または 3（年）
- `payment_option`: No Upfront のみ
- RI ID の列は不要です（スクリプトが行ごとに自動で作ります。[RI ID について](#ri-id-について)を参照）

**CSV 作成時の注意:**
- 同じ条件の行を、うっかり重ねないでください。重ねた行はすべて購入されます。同じ条件の行があると、検証時に警告が表示され（結果に「重なっている行」の件数も表示されます。同じ条件の 2 行目以降の数です）、購入前の最終確認の直前にもう一度警告が表示されますが、そのまま購入を続けられます。1 行の上限（50 台）を超える台数を買うときは、あえて数量を分けて記載し（例: 50 台と 30 台）、警告が出ても意図どおりであることを確認して続けてください
- すでに持っている RI を、CSV を作る前に確認してください。本スクリプトが比べるのは稼働中のインスタンス数だけで、有効期限が残っている RI の数は見ません。去年購入した RI がまだ有効でも、買いすぎの警告は表示されません（確認例: `aws rds describe-reserved-db-instances --region <リージョン>`）
- 購入に「失敗」と表示された行は、同じ CSV のまま同じ月（日本時間）に再実行してください。購入済みの行は購入されません（[一部の購入が失敗した場合](#一部の購入が失敗した場合)を参照）

### 2. 検証実行（デフォルト）

```bash
./rds-ri-launchpad.sh input.csv
```

購入は実行されず、検証のみ行われます。

### 3. 実際の購入

```bash
./rds-ri-launchpad.sh --purchase input.csv
```

**推奨実行時刻:** 4月1日 09:00-09:59（JST）

### 4. 結果確認

実行後、`ri_purchase_result_YYYYMMDD_HHMMSS.txt` が生成されます。

```bash
cat ri_purchase_result_*.txt
```

## 制限事項

- **リージョン:** 東京（ap-northeast-1）、大阪（ap-northeast-3）のみ
- **支払いオプション:** No Upfront のみ
- **並行実行:** 同じユーザーによる同時実行は不可（flock、flock がない環境では mkdir によるロック）
- **データ行数:** 1回の実行あたり最大100行

## セキュリティ機能

- 入力ファイルのパスに親ディレクトリ参照（`..`）を含む場合は拒否（基本的な対策。絶対パスとシンボリックリンクは許可。入力ファイルは読むだけです）
- Offering の内容の確認（支払いオプション、インスタンスクラス、Multi-AZ、期間が CSV の行と一致し、No Upfront の価格の要素がそろっていること。想定と違う行は購入しません）
- インスタンスクラス形式検証
- エンジン名の許可リスト検証
- 同じ条件の行（重複行）の警告
- 行ごとの RI ID 指定による二重購入の防止（[RI ID について](#ri-id-について)を参照）
- 結果ファイルのパーミッション制限（600）
- 購入エラー出力からのアカウント固有情報の除去
- 購入中に認証・権限のエラーが出た場合は、以降の行を購入しない

## エラーハンドリング

スクリプトは以下のエラーを自動的に処理します:

### 入力検証エラー
- **親ディレクトリ参照(..)検出** → 即座に終了
- **ファイル不存在** → エラーメッセージ表示後終了
- **データ行数上限超過** → エラーメッセージ表示後終了
- **不正なインスタンスクラス形式** → 該当行をスキップ
- **無効なエンジン名** → 該当行をスキップ
- **本スクリプト対象外のエンジン（sqlserver-ex, custom-*）** → 理由を表示してスキップ
- **リージョン制限違反** → 該当行をスキップ
- **支払いオプション制限違反** → 該当行をスキップ
- **無効な数量/期間** → 該当行をスキップ

### API エラー
- **Offering 取得失敗** → 該当行をスキップ、次の行を処理継続
- **Offering の内容が想定と違う**（支払いオプション・クラス・Multi-AZ・期間の不一致、時間料金の欠落、前払い額が 0 でない） → 該当行をスキップ、次の行を処理継続
- **稼働インスタンス数の取得失敗** → 警告を表示し、処理は継続（購入も止めません）。件数を検証結果の要約と最終確認の直前に表示します
- **購入API失敗** → エラー詳細を表示、次の行を処理継続
- **購入API の認証・権限エラー** → 以降の行は購入せずに終了（終了コード 4）
- **AWS認証エラー** → スクリプト終了（初回の `sts get-caller-identity` および Offering 取得時の認証エラーの両方で検知）

### 実行制御
- **並行実行検出** → ロックファイルでブロック、エラーメッセージ表示
- **購入可能項目なし** → 検証結果表示後終了
- **確認プロンプトでno（または 60 秒の時間切れ）** → 購入せずに終了（終了コード 5）

### 終了コード

| コード | 意味 |
|---|---|
| 0 | すべて成功、またはすべて購入済み（検証モード: スキップした行も、稼働数を確認できなかった行もない） |
| 1 | 開始前・検証のエラー（入力エラー、購入可能項目なし、Offering 取得時の認証エラーなど。購入していない） |
| 2 | 一部だけ購入（失敗またはスキップした行がある）／検証モードでスキップした行、または稼働数を確認できなかった行がある |
| 3 | 購入をすべて失敗 |
| 4 | 購入中の認証・権限エラーで中止（それ以降の行は購入していない） |
| 5 | 確認プロンプトで no、または時間切れ（購入していない） |
| 130 / 143 | Ctrl+C などで中断（結果ファイルは作られない。[購入の途中で中断した場合](#購入の途中で中断した場合)を参照） |

購入モードでは、稼働数を確認できなかった行があっても、確認プロンプトで yes と答えて全件を購入できた場合は 0 です。

v3.9 までは、一部だけ購入できた場合や確認プロンプトで no と答えた場合も終了コード 0 でした。

## トラブルシューティング

### Offering が見つからない
- インスタンスクラス、エンジン、MultiAZ の組み合わせを確認
- リージョンで提供されているか AWS コンソールで確認

### 購入失敗
- IAM 権限を確認（`rds:PurchaseReservedDBInstancesOffering`）
- アカウントの購入制限を確認
- エラーメッセージの詳細を確認

### 一部の購入が失敗した場合
- 結果ファイル（`ri_purchase_result_*.txt`）で失敗した行を確認してください
- 「失敗」と表示された行でも、通信エラーなどで購入自体は完了している場合があります
- **同じ CSV ファイルを、書き換えずに同じ月（日本時間）に再実行してください。** 購入済みの行は RI ID が同じため購入されず「購入済み」と表示され、まだ購入されていない行だけが購入されます
- 月をまたいで再実行する場合や、CSV の行を書き換える（失敗した行だけの CSV を作るなど）場合は RI ID が変わり、購入済みかどうかを判定できません。**再実行の前に、失敗した行のリージョンで `aws rds describe-reserved-db-instances --region <リージョン>` を実行し、購入済みでないことを確認してください**

### RI ID について
- RI ID（`--reserved-db-instance-id`）は、スクリプトが CSV の各行の内容と実行した年月（日本時間）から自動で作り、購入時に行ごとに指定します。CSV に RI ID の列を書く必要はありません。形式は `rdsri-<年月（日本時間）>-<行の内容から作る数字>-<同じ内容の何行目か>` です（例: `rdsri-202704-4135314183-1`）。検証結果と結果ファイルに表示されます
- 同じ RI ID の RI がすでにあると、購入 API は `ReservedDBInstanceAlreadyExists` を返して購入しません。このため、AWS CLI が通信エラーなどで自動再試行しても、同じ行が二重に購入されることはありません
- 行の内容（リージョン、種別、インスタンスクラス、エンジン、Multi-AZ、数量、期間、支払い方法）がまったく同じ行は、2 行目以降も別の RI ID（末尾が -2、-3 …）になり、それぞれ購入されます
- 年月が RI ID に入るため、翌月以降に同じ CSV で購入する場合（翌年の更新購入など）は、新しい RI ID で購入されます

### 同じ月に追加で購入する場合
RI ID は CSV の行の内容（条件と数量）と年月から作ります。ファイル名は使わないため、**ファイル名を変えたり別の CSV にしたりしても、行の内容が同じなら RI ID は同じです**。

| 同じ月（日本時間）に追加で実行する行 | 結果 |
|---|---|
| 条件（リージョン、種別、インスタンスクラス、エンジン、Multi-AZ、期間、支払い方法）が1つでも違う | 新しい RI ID になり、購入されます |
| 条件は同じで、数量が違う（例: 前回は2台、今回は1台） | 新しい RI ID になり、購入されます |
| 条件も数量も、購入済みの行と同じ | 同じ RI ID になり、「購入済み」と表示されて購入されません（別の CSV でも同じです） |

- 条件も数量も同じ RI を同じ月に追加で購入する場合は、購入済みの行と数量を変えて書いてください（例: 購入済みが数量2の1行で、2台追加するなら、数量1の行を2行）。数量が違うため新しい RI ID になり、2行目は末尾の番号（-2）で別の RI ID になるため、それぞれ購入されます。このとき「同じ条件の行が既にあります」と警告が出ますが、意図した購入であればそのまま進めてください
- 追加で購入する前に、`aws rds describe-reserved-db-instances --region <リージョン>` で購入済みの RI を確認し、二重に購入しないよう注意してください

### 購入の途中で中断した場合
スクリプトが結果ファイルを書くのは、すべての行の購入が終わったあとです。購入の途中で中断した場合（Ctrl+C、端末やブラウザの切断、CloudShell のセッション切れなど）、結果ファイルは作られません。どの行まで購入されたかは、次の方法で確かめてください。
- `aws rds describe-reserved-db-instances --region <リージョン>` で、`rdsri-<年月>-` で始まる RI ID の RI を確かめる（CSV に含むすべてのリージョン）
- CloudTrail を有効にしている場合は、`PurchaseReservedDBInstancesOffering` の記録を確かめる

確かめたあとは、同じ月（日本時間）のうちに同じ CSV をそのまま再実行してください。購入済みの行は RI ID が同じため購入されません。月をまたぐ場合は、購入済みの行を CSV から消してから再実行してください。

### スロットリング・APIエラーが多発する場合
- 本スクリプトは1回の実行あたり10〜100行程度の入力を想定しています
- 大量の入力（100行超）を処理する場合、AWS APIのスロットリングが発生する可能性があります
- その場合はCSVファイルを分割し、複数回に分けて実行してください

### ロックファイルエラー
CloudShell など flock がある環境では、プロセス終了時にロックが自動で解除されるため対応は不要です。
flock がない環境（macOS など）で異常終了後にロックが残った場合は、他に実行中のプロセスがないことを確認のうえ削除してください。
```bash
rm -rf ~/.rds_ri_purchase_lock
```

### AWS CLI エラー
```bash
# 認証情報確認
aws sts get-caller-identity

# RDS API 疎通確認
aws rds describe-reserved-db-instances-offerings --region ap-northeast-1 --max-records 1
```

## 稼働インスタンス数の確認について

稼働中インスタンス数の取得は AWS CLI v2 のクライアントサイド自動ページネーションに依存しています。100台を超えるインスタンスがある環境でも全件が取得されますが、AWS CLI v1 環境では正しく動作しない可能性があります。

- 稼働数は、購入数量が稼働数を超えていないかを警告するための参考値です。同じクラス・条件のインスタンスを数えます（サイズの柔軟性や Single-AZ / Multi-AZ の換算は考慮しません）
- Oracle、SQL Server、Db2 は、ライセンスモデル（LI / BYOL / Marketplace）もそろえて数えます
- 稼働数の取得に失敗した行があっても、購入は止めません。件数を検証結果の要約と最終確認の直前に表示するので、確かめたうえで続けるかどうかを決めてください

## 必要な IAM 権限

一時的な認証情報（IAM ロールの引き受け、IAM Identity Center、CloudShell）を使い、IAM ユーザーの長期のアクセスキーは使わないでください。

| 権限 | 用途 |
|---|---|
| `rds:DescribeReservedDBInstancesOfferings` | Offering の検索 |
| `rds:DescribeDBInstances` | 稼働インスタンス数の確認 |
| `rds:DescribeReservedDBInstances` | 中断後や再実行前に、購入済みの RI を手動で確認（スクリプトは呼び出しません） |
| `rds:PurchaseReservedDBInstancesOffering` | 購入（`--purchase` のときだけ） |
| `sts:GetCallerIdentity` | アカウント ID の表示（IAM のポリシーで許可しなくても呼べます） |

購入用ロールのポリシーの例（`111122223333` はお客様のアカウント ID に置き換える。AWS のコマーシャルのパーティション向け）:

```json
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "ReadForValidation",
      "Effect": "Allow",
      "Action": [
        "rds:DescribeReservedDBInstancesOfferings",
        "rds:DescribeDBInstances",
        "rds:DescribeReservedDBInstances"
      ],
      "Resource": "*",
      "Condition": { "StringEquals": { "aws:RequestedRegion": ["ap-northeast-1", "ap-northeast-3"] } }
    },
    {
      "Sid": "PurchaseRIWithScriptIdOnly",
      "Effect": "Allow",
      "Action": "rds:PurchaseReservedDBInstancesOffering",
      "Resource": [
        "arn:aws:rds:ap-northeast-1:111122223333:ri:rdsri-*",
        "arn:aws:rds:ap-northeast-3:111122223333:ri:rdsri-*"
      ]
    }
  ]
}
```

- 購入 API の `Resource` は、リージョン、アカウント、RI ID の形式（スクリプトが付ける `rdsri-` で始まる ID）で限定しています。このロールでは、ほかの形式の RI ID で購入できません（`rds:PurchaseReservedDBInstancesOffering` のリソースタイプは `ri`。参考: [Actions, resources, and condition keys for Amazon RDS](https://docs.aws.amazon.com/service-authorization/latest/reference/list_amazonrds.html)）
- 購入用ロールでは MFA を必須にしてください。認証方式が分からない場合は、購入の前に AWS アカウントまたは IAM Identity Center の管理者に確認してください

| 認証方式 | MFA の付け方 |
|---|---|
| IAM Identity Center（内蔵のディレクトリ。コンソールから CloudShell を使う場合を含む） | IAM Identity Center の設定で MFA を必須にします（参考: [Configure MFA device enforcement](https://docs.aws.amazon.com/singlesignon/latest/userguide/how-to-configure-mfa-device-enforcement.html)）。フェデレーションの ID には `aws:MultiFactorAuthPresent` が付かないため、IAM のポリシーに MFA の条件を書くと購入できなくなります |
| IAM Identity Center と外部の IdP（Microsoft Entra ID、Okta など） | 外部の IdP の側（条件付きアクセスなど）で MFA を必須にします |
| IAM ユーザーから購入用ロールを引き受ける | 購入用ロールの信頼ポリシーに `"Bool": {"aws:MultiFactorAuthPresent": "true"}` を付け、MFA を使ってロールを引き受けます |
| IAM ユーザーの長期のアクセスキー | 使わないでください |

- 購入があったことを管理者が把握できるよう、購入 API の通知を設定することを勧めます。EventBridge の既定のイベントバスにルールを作り、CloudTrail が記録した `PurchaseReservedDBInstancesOffering` を検知して、SNS で管理者や共有のメールアドレスに通知します。CloudTrail の証跡（ログの記録を有効にしたもの）が必要です。ルールは購入するリージョンごとに作ってください（参考: [AWS service events delivered via AWS CloudTrail](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-service-event-cloudtrail.html)）

```json
{
  "source": ["aws.rds"],
  "detail-type": ["AWS API Call via CloudTrail"],
  "detail": { "eventSource": ["rds.amazonaws.com"], "eventName": ["PurchaseReservedDBInstancesOffering"] }
}
```

## 試験

`tests/run_tests.sh` は、偽の `aws` コマンド（`tests/fake-bin/aws`）でスクリプトを動かし、検証モードと購入モードの動作（Offering の内容の確認、稼働数の取得失敗、確認プロンプト、終了コード、ライセンスモデルなど）を確かめます。AWS には接続しません。`jq`、`perl`、ShellCheck が必要です（ShellCheck がない環境では、その項目を FAIL にします）。

```bash
bash tests/run_tests.sh
```

## サンプル

`sample.csv` は入力検証の確認用です。購入には使用しないでください。

```bash
# 検証のみ
./rds-ri-launchpad.sh sample.csv
```

実際に購入するときは、内容を確認した入力ファイル（例: `input.csv`）を使用してください。

```bash
./rds-ri-launchpad.sh --purchase input.csv
```

## 注意事項

このスクリプトはサンプルとして提供されています。使用は自己責任でお願いします。本番環境での使用前に必ずテスト環境で動作確認してください。

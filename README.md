# RDS Reserved Instance 一括購入スクリプト

AWS CloudShell で RDS/Aurora の Reserved Instance を確認、一括購入するスクリプトです。

## 前提条件

- AWS CloudShell 環境（AWS CLI v2）
- RDS Reserved Instance 購入権限を持つ IAM ロール
- `jq` コマンド（CloudShell にプリインストール済み）

## 使用方法

### 1. 入力ファイルの準備

CSV形式で購入情報を記載します。

csv
region,db_type,instance_class,engine,multi_az,quantity,duration,payment_option
ap-northeast-1,RDS,db.t3.medium,mysql,yes,2,1,No Upfront
ap-northeast-1,Aurora,db.r5.large,aurora-mysql,no,3,3,No Upfront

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

**CSV 作成時の注意:**
- 同じ条件の行を、うっかり重ねないでください。重ねた行はすべて購入されます。同じ条件の行があると、検証時に警告が表示され（結果に「重なっている行」の件数も表示されます。同じ条件の 2 行目以降の数です）、購入前の最終確認の直前にもう一度警告が表示されますが、そのまま購入を続けられます。1 行の上限（50 台）を超える台数を買うときは、あえて数量を分けて記載し（例: 50 台と 30 台）、警告が出ても意図どおりであることを確認して続けてください
- すでに持っている RI を、CSV を作る前に確認してください。本スクリプトが比べるのは稼働中のインスタンス数だけで、有効期限が残っている RI の数は見ません。去年購入した RI がまだ有効でも、買いすぎの警告は表示されません（確認例: `aws rds describe-reserved-db-instances --region <リージョン>`）
- 購入に「失敗」と表示された行は、同じ CSV のまま同じ月（日本時間）に再実行してください。購入済みの行は購入されません（[一部の購入が失敗した場合](#一部の購入が失敗した場合)を参照）

### 2. 検証実行（デフォルト）

bash
./rds-ri-launchpad.sh input.csv

購入は実行されず、検証のみ行われます。

### 3. 実際の購入

bash
./rds-ri-launchpad.sh --purchase input.csv

**推奨実行時刻:** 4月1日 09:00-09:59（JST）

### 4. 結果確認

実行後、`ri_purchase_result_YYYYMMDD_HHMMSS.txt` が生成されます。

bash
cat ri_purchase_result_*.txt

## 制限事項

- **リージョン:** 東京（ap-northeast-1）、大阪（ap-northeast-3）のみ
- **支払いオプション:** No Upfront のみ
- **並行実行:** 同じユーザーによる同時実行は不可（flock、flock がない環境では mkdir によるロック）
- **データ行数:** 1回の実行あたり最大100行

## セキュリティ機能

- パストラバーサル対策
- インスタンスクラス形式検証
- エンジン名ホワイトリスト検証
- 同じ条件の行（重複行）の警告
- 行ごとの RI ID 指定による二重購入の防止（[RI ID について](#ri-id-について)を参照）
- 結果ファイルのパーミッション制限（600）
- 購入エラー出力からのアカウント固有情報の除去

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
- **購入API失敗** → エラー詳細を表示、次の行を処理継続
- **AWS認証エラー** → スクリプト終了（初回の `sts get-caller-identity` および Offering 取得時の認証エラーの両方で検知）

### 実行制御
- **並行実行検出** → ロックファイルでブロック、エラーメッセージ表示
- **購入可能項目なし** → 検証結果表示後終了
- **確認プロンプトでno** → 安全に終了

### 終了コード
- `0`: 正常終了（検証のみ、または購入成功）
- `1`: エラー終了（入力エラー、全購入失敗、購入可能項目なし、認証エラー）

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
- 購入する行ごとに RI ID（`--reserved-db-instance-id`）を指定します。形式は `rdsri-<年月（日本時間）>-<行の内容から作る数字>-<同じ内容の何行目か>` です（例: `rdsri-202704-4135314183-1`）。検証結果と結果ファイルに表示されます
- 同じ RI ID の RI がすでにあると、購入 API は `ReservedDBInstanceAlreadyExists` を返して購入しません。このため、AWS CLI が通信エラーなどで自動再試行しても、同じ行が二重に購入されることはありません
- 行の内容（リージョン、種別、インスタンスクラス、エンジン、Multi-AZ、数量、期間、支払い方法）がまったく同じ行は、2 行目以降も別の RI ID（末尾が -2、-3 …）になり、それぞれ購入されます
- 年月が RI ID に入るため、翌月以降に同じ CSV で購入する場合（翌年の更新購入など）は、新しい RI ID で購入されます

### スロットリング・APIエラーが多発する場合
- 本スクリプトは1回の実行あたり10〜100行程度の入力を想定しています
- 大量の入力（100行超）を処理する場合、AWS APIのスロットリングが発生する可能性があります
- その場合はCSVファイルを分割し、複数回に分けて実行してください

### ロックファイルエラー
CloudShell など flock がある環境では、プロセス終了時にロックが自動で解除されるため対応は不要です。
flock がない環境（macOS など）で異常終了後にロックが残った場合は、他に実行中のプロセスがないことを確認のうえ削除してください。
bash
rm -rf ~/.rds_ri_purchase_lock

### AWS CLI エラー
bash
# 認証情報確認
aws sts get-caller-identity

# RDS API 疎通確認
aws rds describe-reserved-db-instances-offerings --region ap-northeast-1 --max-records 1

## 稼働インスタンス数の確認について

稼働中インスタンス数の取得は AWS CLI v2 のクライアントサイド自動ページネーションに依存しています。100台を超えるインスタンスがある環境でも全件が取得されますが、AWS CLI v1 環境では正しく動作しない可能性があります。

## サンプル

bash
# 検証のみ
./rds-ri-launchpad.sh sample.csv

# 購入実行
./rds-ri-launchpad.sh --purchase sample.csv

## 注意事項

このスクリプトはサンプルとして提供されています。使用は自己責任でお願いします。本番環境での使用前に必ずテスト環境で動作確認してください。

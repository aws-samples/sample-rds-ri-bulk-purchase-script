#!/bin/bash
# rds-ri-launchpad.sh の回帰試験。本物の AWS には接続しない（tests/fake-bin/aws を使う）。
# 使い方: bash tests/run_tests.sh   （jq と ShellCheck が必要。ShellCheck がなければ FAIL にする）
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
S="$ROOT/rds-ri-launchpad.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/rdsri-tests.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
export FAKE_LOG="$WORK/calls.log"
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "PASS $1"; }
ng()   { FAIL=$((FAIL + 1)); echo "FAIL $1"; }

# 静的な確認
bash -n "$S" && ok "bash -n" || ng "bash -n"
[ -x /bin/bash ] && { /bin/bash -n "$S" && ok "/bin/bash -n" || ng "/bin/bash -n"; }
if LC_ALL=C grep -qE '\$[A-Za-z_][A-Za-z0-9_]*[^ -~]' "$S"; then ng "変数の直後に日本語（bash 3.2 で停止する）"; else ok "変数の直後に日本語がない"; fi
if command -v shellcheck >/dev/null 2>&1; then
  shellcheck -S warning "$S" >/dev/null && ok "shellcheck（warning 以上 0 件）" || ng "shellcheck"
else
  ng "shellcheck（未インストール。インストールしてから実行してください）"
fi

CSV="$WORK/in.csv"
printf 'region,db_type,instance_class,engine,multi_az,quantity,duration,payment_option\nap-northeast-1,RDS,db.t3.medium,mysql,no,2,1,No Upfront\nap-northeast-3,RDS,db.t3.large,postgresql,yes,1,1,No Upfront\n' > "$CSV"
run() { # run <名前> <期待する終了コード> <期待する購入呼び出し回数> <入力> [環境変数...] -- <スクリプトの引数...>
  local name=$1 want_rc=$2 want_buy=$3 input=$4; shift 4
  local envs=(); while [ "$1" != "--" ]; do envs+=("$1"); shift; done; shift
  : > "$FAKE_LOG"
  # ロックは試験ごとの HOME に置く（実行中の本物のロックと重ならないように）
  (cd "$WORK" && printf "$input" | env HOME="$WORK/home" PATH="$HERE/fake-bin:$PATH" ${envs[@]+"${envs[@]}"} /bin/bash "$S" "$@" > "$WORK/out.txt" 2>&1); local rc=$?
  local buys; buys=$(grep -c purchase-reserved "$FAKE_LOG")
  if [ "$rc" = "$want_rc" ] && [ "$buys" = "$want_buy" ]; then ok "$name"; else ng "$name (rc=$rc/$want_rc, 購入呼び出し=$buys/$want_buy)"; fi
}
plain() { perl -pe 's/\e\[[0-9;]*m//g' "$WORK/out.txt"; }
mkdir -p "$WORK/home"
# 推奨時刻の確認（4/1 9 時以外）と最終確認に yes
ANS='yes\nyes\n'

# 検証モード
run "検証モード: 正常は 0" 0 0 '' -- "$CSV"
run "検証モード: 時間料金の欠落はスキップ（2）" 2 0 '' FAKE_PRICE=null_recurring -- "$CSV"
run "検証モード: Hourly 以外はスキップ（2）" 2 0 '' FAKE_PRICE=nonhourly -- "$CSV"
run "検証モード: No Upfront で前払いありはスキップ（2）" 2 0 '' FAKE_PRICE=upfront_nonzero -- "$CSV"
run "検証モード: 支払いオプションが違う Offering はスキップ（2）" 2 0 '' FAKE_PRICE=wrong_type -- "$CSV"
run "検証モード: 稼働数の取得に失敗したら 2（検証が不完全）" 2 0 '' FAKE_INV_FAIL=1 -- "$CSV"
plain | grep -q "稼働数を確認できなかった行: 2件" && ok "検証の要約に、稼働数を確認できなかった行の件数を出す" || ng "検証の要約に、稼働数を確認できなかった行の件数を出す"

# 購入モード
run "購入: 全件成功は 0" 0 2 "$ANS" FAKE_PURCHASE=ok,ok -- --purchase "$CSV"
run "購入: 一部失敗は 2" 2 2 "$ANS" FAKE_PURCHASE=ok,fail -- --purchase "$CSV"
run "購入: 全件失敗は 3" 3 2 "$ANS" FAKE_PURCHASE=fail,fail -- --purchase "$CSV"
run "購入: 認証エラーで中止は 4（残りは購入しない）" 4 1 "$ANS" FAKE_PURCHASE=deny,ok -- --purchase "$CSV"
plain | grep -q "未実行: 1" && ok "認証エラーで中止したとき未実行の件数を出す" || ng "認証エラーで中止したとき未実行の件数を出す"
run "購入: 全件購入済みは 0" 0 2 "$ANS" FAKE_PURCHASE=exists,exists -- --purchase "$CSV"
run "購入: 推奨時刻外の確認で no は 5" 5 0 'no\n' -- --purchase "$CSV"
run "購入: 最終確認で no は 5" 5 0 'yes\nno\n' -- --purchase "$CSV"
run "購入: 入力なし（時間切れ相当）は 5" 5 0 '' -- --purchase "$CSV"
run "購入: 稼働数の取得に失敗しても購入する（案 3）" 0 2 "$ANS" FAKE_INV_FAIL=1 FAKE_PURCHASE=ok,ok -- --purchase "$CSV"
plain | grep -q "稼働数を確認できなかった行が 2 件あります" && ok "最終確認の前に、稼働数を確認できなかった行の件数を出す" || ng "最終確認の前に、稼働数を確認できなかった行の件数を出す"
run "購入: 時間料金の欠落は購入しない（購入可能な行なし 1）" 1 0 "$ANS" FAKE_PRICE=null_recurring -- --purchase "$CSV"

# スキップした行を含む購入は 2
printf 'region,db_type,instance_class,engine,multi_az,quantity,duration,payment_option\nap-northeast-1,RDS,db.t3.medium,mysql,no,2,1,No Upfront\nap-northeast-1,RDS,db.t3.medium,mysql,yse,1,1,No Upfront\n' > "$WORK/skip.csv"
run "購入: スキップした行があれば 2" 2 1 "$ANS" FAKE_PURCHASE=ok -- --purchase "$WORK/skip.csv"

# README で sample.csv を購入に使っていないこと（sample.csv は入力検証の確認用）
if grep -q -- '--purchase sample.csv' "$ROOT/README.md"; then ng "README で sample.csv を購入に使っている"; else ok "README で sample.csv を購入に使っていない"; fi

# LicenseModel
printf 'region,db_type,instance_class,engine,multi_az,quantity,duration,payment_option\nap-northeast-1,RDS,db.r5.large,oracle-se2,no,1,1,No Upfront\nap-northeast-1,RDS,db.r5.large,oracle-se2-byol,no,1,1,No Upfront\nap-northeast-1,RDS,db.r5.large,mysql,no,1,1,No Upfront\n' > "$WORK/lic.csv"
run "検証モード: LicenseModel の確認用" 0 0 '' -- "$WORK/lic.csv"
grep 'describe-db-instances' "$FAKE_LOG" | sed -n 1p | grep -q "LicenseModel==\`license-included\`" && ok "oracle-se2 は LI で数える" || ng "oracle-se2 は LI で数える"
grep 'describe-db-instances' "$FAKE_LOG" | sed -n 2p | grep -q "LicenseModel==\`bring-your-own-license\`" && ok "oracle-se2-byol は BYOL で数える" || ng "oracle-se2-byol は BYOL で数える"
grep 'describe-db-instances' "$FAKE_LOG" | sed -n 3p | grep -q "LicenseModel" && ng "mysql に LicenseModel を付けない" || ok "mysql に LicenseModel を付けない"
plain | grep -q "Offering: off-li \[oracle-se2(li)\]" && ok "oracle-se2 は LI の Offering を選ぶ" || ng "oracle-se2 は LI の Offering を選ぶ"
plain | grep -q "Offering: off-byol \[oracle-se2(byol)\]" && ok "oracle-se2-byol は BYOL の Offering を選ぶ" || ng "oracle-se2-byol は BYOL の Offering を選ぶ"

echo ""
echo "結果: PASS $PASS / FAIL $FAIL"
[ "$FAIL" -eq 0 ]

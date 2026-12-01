#!/usr/bin/env bash
# 使い方: handoff.sh <ブランチ名> <スペース名>
#
# 今の Claude Code のセッションを、<ブランチ名> のワークツリーで開く新しい
# herdr スペースへ移す。新しいスペースのシェルが、この Claude のターンが
# 終わるのを待って /exit を送り、終了を見届けてから --resume する。
set -euo pipefail

die() { echo "handoff: $*" >&2; exit 1; }

(( $# == 2 )) || die "使い方: handoff.sh <ブランチ名> <スペース名>"
branch=$1
name=$2

[[ -n ${HC_TERMINAL_ID:-} ]] || die "herdr の端末の外なので移れない"
[[ -n ${CLAUDE_CODE_SESSION_ID:-} && -n ${CLAUDE_PID:-} ]] || die "Claude Code の外から呼ばれた"

old=$HC_TERMINAL_ID
sid=$CLAUDE_CODE_SESSION_ID
pid=$CLAUDE_PID

json_get() { python3 -c 'import json,sys; v=json.load(sys.stdin).get(sys.argv[1]); print(v if v is not None else "")' "$1"; }

# hc run で起動された子エージェントは、親が待っているので移らない。
parent=$(hc get "$old" --json | json_get parent)
[[ -z $parent ]] || die "hc の子エージェント (親 $parent) なので移らない"

# 再開後に再び呼ばれて移り続けないよう、claude 本体が既に linked worktree にいれば止める。
# Bash ツールの $PWD は cd で動くので、本体の cwd を見る。
here=$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')
if [[ -n $here ]] && here_common=$(git -C "$here" rev-parse --path-format=absolute --git-common-dir 2>/dev/null); then
  here_top=$(git -C "$here" rev-parse --path-format=absolute --show-toplevel)
  [[ $here_common == "$here_top/.git" ]] || die "既にワークツリー $here_top の中にいるので移らない"
fi

wt=$(command gwq get "$branch" 2>/dev/null) || die "$branch のワークツリーが無い。先に gwq add する"
[[ -d $wt ]] || die "ワークツリー $wt が無い"
common=$(git -C "$wt" rev-parse --path-format=absolute --git-common-dir)
top=$(git -C "$wt" rev-parse --path-format=absolute --show-toplevel)
[[ $common != "$top/.git" ]] || die "$wt はメインのチェックアウトなので入れ子にならない"

# 権限モードを引き継ぐ。--resume は既定のモードで起動するため。
mode=$(grep -h '"type":"permission-mode"' "$HOME"/.claude/projects/*/"$sid".jsonl 2>/dev/null \
  | tail -1 | json_get permissionMode || true)

prompt="ブランチ $branch のワークツリー $wt を開いた herdr スペースへ移った。cwd はここになっている。直前の依頼の続きを進めて"

# 単一引用符でくくる。%q は非 ASCII を bash 独自の形に変え、zsh で崩れることがある
q() { local s=${1//\'/\'\\\'\'}; printf "'%s'" "$s"; }
resume="claude --resume $(q "$sid")${mode:+ --permission-mode $(q "$mode")} $(q "$prompt")"

# 新しいペインで動かす手順。
# - hc wait はターンが終わるか一定時間で戻るので、ended になるまで繰り返す
# - hc send は送り手の端末 ID があると本文が <hc from> で包まれ、/exit が
#   スラッシュコマンドにならない。env -u で外して素の入力として送る
# - 元の Claude が終わる前に --resume すると、同じセッションに 2 つが書き込む。
#   60 秒待っても終わらなければ再開しない
inner=$(cat <<EOF
echo "handoff: $old のターンが終わるのを待っています"
until hc wait $(q "$old") --json 2>/dev/null | grep -q '"ended":true'; do :; done
env -u HC_TERMINAL_ID hc send $(q "$old") /exit >/dev/null
for i in {1..60}; do kill -0 $pid 2>/dev/null || break; sleep 1; done
if kill -0 $pid 2>/dev/null; then
  echo "handoff: 元の Claude (pid $pid) が終わらないので再開しません。終了後に次を実行:"
  echo $(q "$resume")
else
  $resume
fi
exec /bin/zsh -l
EOF
)

argv=$(python3 -c 'import json,sys; print(json.dumps(["/bin/zsh", "-lic", sys.argv[1]]))' "$inner")
herdr-app do space.new --name "$name" --folder "$wt" --argv "$argv"
echo "handoff: 新しいスペース「${name}」が待機中。このターンをすぐ終えること"

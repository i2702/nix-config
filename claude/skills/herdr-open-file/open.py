"""herdr の自動タイル分割 (mods/autotile と同じ規則) で新しいペインを作り、ファイルをエディタで開く。

使い方: python3 -I open.py <file> [<editor>]   (editor の既定は nvim)

起点は、このスクリプトを呼んだ端末 ($HC_TERMINAL_ID) のペインとそのタブにする。表示中のスペースの
フォーカスを起点にしない理由: ユーザーが別のスペースを見ていると、そちらに開いてしまうため。
$HC_TERMINAL_ID が無い・見つからないときだけ、表示中のフォーカスを起点にする。

分割先の選び方は ~/.config/herdr-app/mods/autotile/main.js の autotile() と同じにする:
起点のペインがタブの全幅 (面積比 0.6 超) を占めるなら右へ、全高を占めるなら下へ割る。
どちらでもなければ、全幅か全高を占める他のペインのうち最大のものを割る。
mod を呼ばずに同じ計算をここで繰り返すのは、mod.open (alt-s と同じ経路) が分割後のペインに
起動するプログラムを渡せず、空のシェルが開くだけになるため。pane.split は argv を受け取れる。
どのペインも割れない (4 分割済み) ときは、起点のペインを右へ割る。
画像はターミナルの nvim では見られないので、ペインを作らず macOS の open で既定のアプリに開かせる。
"""
import json
import os
import shutil
import subprocess
import sys

THRESHOLD = 0.6
IMAGE_EXTS = {".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg", ".bmp", ".tif", ".tiff", ".heic", ".avif"}


def run_json(args, stdin=None, last_line=False):
    out = subprocess.run(args, input=stdin, capture_output=True, text=True, check=True).stdout.strip()
    # hc connect は 1 行 1 応答 (JSON-RPC) で、herdr-app は複数行に整形した JSON を 1 つ出す
    return json.loads(out.splitlines()[-1] if last_line else out)


def block_rects(node, w, h, out):
    if node["type"] == "block":
        out.append({"pane": node["id"], "w": w, "h": h})
        return out
    children = node.get("children") or []
    weights = [(c.get("size") or {}).get("weight", 1) for c in children]
    total = sum(weights) or 1
    for c, wt in zip(children, weights):
        f = wt / total
        if node["type"] == "row":
            block_rects(c, w * f, h, out)
        elif node["type"] == "column":
            block_rects(c, w, h * f, out)
        else:
            block_rects(c, w, h, out)
    return out


def find_pane(node, terminal):
    if node["type"] == "block":
        return node["id"] if (node.get("content") or {}).get("terminal") == terminal else None
    for c in node.get("children") or []:
        hit = find_pane(c, terminal)
        if hit:
            return hit
    return None


def find_own_pane(doc, terminal):
    """自分の端末を表示しているペインと、そのタブを返す。"""
    if not terminal:
        return None, None
    for sp in doc["spaces"]:
        for t in sp["tabs"]:
            pane = find_pane(t["root"], terminal)
            if pane:
                return t, pane
    return None, None


def direction_of(r):
    if r["w"] > THRESHOLD:
        return "right"
    if r["h"] > THRESHOLD:
        return "down"
    return None


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: open.py <file> [<editor>]")
    path = os.path.realpath(sys.argv[1])
    if os.path.splitext(path)[1].lower() in IMAGE_EXTS:
        subprocess.run(["open", path], check=True)
        print(json.dumps({"opened_with": "open", "path": path}))
        return
    editor = sys.argv[2] if len(sys.argv) > 2 else "nvim"
    # herdr-core が起動するプログラムの PATH には ~/.nix-profile/bin が無く、名前だけでは nvim が見つからない
    argv = [shutil.which(editor) or editor, path]

    req = json.dumps({"jsonrpc": "2.0", "id": 1, "method": "doc.get", "params": {"name": "herdr-app"}})
    doc = run_json(["hc", "connect"], stdin=req + "\n", last_line=True)["result"]["value"]
    tab, origin = find_own_pane(doc, os.environ.get("HC_TERMINAL_ID"))
    if tab is None:
        status = run_json(["herdr-app", "status"])
        origin = status["focused_pane"]
        tab = next(
            (t for s in doc["spaces"] if s["id"] == status["space"] for t in s["tabs"] if t["id"] == status["tab"]),
            None,
        )

    target = None
    if tab:
        rects = [dict(r, dir=direction_of(r)) for r in block_rects(tab["root"], 1, 1, [])]
        target = next((r for r in rects if r["pane"] == origin and r["dir"]), None)
        if target is None:
            cands = sorted((r for r in rects if r["dir"]), key=lambda r: r["w"] * r["h"], reverse=True)
            target = cands[0] if cands else None

    if target:
        cmd = {"pane": target["pane"], "direction": target["dir"], "argv": argv}
        res = run_json(["herdr-app", "do", "pane.split", json.dumps(cmd)])
    elif origin:
        # 4 分割済み。terminal.open の新しいタブは表示中のスペースに作られるので使わず、起点のペインを右へ割る
        cmd = {"pane": origin, "direction": "right", "argv": argv}
        res = run_json(["herdr-app", "do", "pane.split", json.dumps(cmd)])
    else:
        sys.exit("開く先のペインが見つからない")
    print(json.dumps({"split": target and {"pane": target["pane"], "direction": target["dir"]}, **res}))


main()

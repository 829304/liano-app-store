#!/usr/bin/env bash
# 本地同步 Liano's ipasource 的 apps.json，有变化就提交并推送。
# 原先由 GitHub Actions 的 schedule 触发；Actions 定时调度延迟可达数小时，
# 故改成本机 systemd timer 每小时跑本脚本。
set -euo pipefail

REPO_DIR="${REPO_DIR:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$REPO_DIR"

GH_TOKEN="${GH_TOKEN:-$(cat "$HOME/.config/hermes/github_token" 2>/dev/null || true)}"
if [ -z "$GH_TOKEN" ]; then GH_TOKEN="$(gh auth token 2>/dev/null || true)"; fi
[ -n "$GH_TOKEN" ] || { echo "没有可用的 GH_TOKEN" >&2; exit 1; }
export GH_TOKEN

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

api() { curl -fsSL --retry 3 --retry-delay 2 -H "Authorization: Bearer $GH_TOKEN" "https://api.github.com/$1"; }

write_app() { # bundle version published body url size
  jq --arg b "$1" --arg v "$2" --arg d "$3" --arg body "$4" --arg url "$5" --argjson size "$6" \
    '(.apps[] | select(.bundleIdentifier == $b)) |= (.version=$v | .versionDate=$d | .versionDescription=$body | .downloadURL=$url | .size=$size | .versions=[{"version":$v,"date":$d,"localizedDescription":$body,"downloadURL":$url,"size":$size}])' \
    apps.json > tmp.json && mv tmp.json apps.json
}

# 取 /releases/latest（最新正式版）；strip_v=1 时把 tag 前缀 v 去掉
sync_latest() {
  local repo=$1 bundle=$2 label=$3 strip_v=${4:-0}
  local f="$WORK/rel_$(echo "$repo" | tr '/' '_').json"
  api "repos/$repo/releases/latest" > "$f"
  local url size tag pub body
  url=$(jq -r '[.assets[] | select(.name | ascii_downcase | endswith(".ipa")) | .browser_download_url][0] // empty' "$f")
  size=$(jq -r '[.assets[] | select(.name | ascii_downcase | endswith(".ipa")) | .size][0] // empty' "$f")
  tag=$(jq -r '.tag_name // empty' "$f")
  pub=$(jq -r '.published_at // empty' "$f")
  body=$(jq -r '.body // ""' "$f")
  [ "$strip_v" = 1 ] && tag=${tag#v}
  if [ -z "$url" ] || [ -z "$size" ] || [ -z "$tag" ]; then echo "$label: 未找到 IPA 或版本信息，跳过"; return 0; fi
  write_app "$bundle" "$tag" "$pub" "$body" "$url" "$size"
  echo "$label: $tag / $size bytes"
}

# 扫描最近 per 个 release，取发布日期最新且带 .ipa 的那个
# from=tag|asset 决定版本号从 tag 还是 IPA 文件名推导；sedx 是版本号清洗表达式
sync_scan() {
  local repo=$1 bundle=$2 label=$3 per=$4 sedx=$5 from=${6:-tag}
  local f="$WORK/rel_$(echo "$repo" | tr '/' '_').json"
  api "repos/$repo/releases?per_page=$per" > "$f"
  local rel
  rel=$(jq -c '[.[] | select(.draft == false) | select(any(.assets[]?; (.name | ascii_downcase | endswith(".ipa"))))] | sort_by(.published_at) | reverse | .[0] // empty' "$f")
  if [ -z "$rel" ]; then echo "$label: 最近 $per 个 release 里没有 IPA，跳过"; return 0; fi
  local url name size tag pub body ver
  url=$(echo "$rel" | jq -r '[.assets[] | select(.name | ascii_downcase | endswith(".ipa")) | .browser_download_url][0] // empty')
  name=$(echo "$rel" | jq -r '[.assets[] | select(.name | ascii_downcase | endswith(".ipa")) | .name][0] // empty')
  size=$(echo "$rel" | jq -r '[.assets[] | select(.name | ascii_downcase | endswith(".ipa")) | .size][0] // empty')
  tag=$(echo "$rel" | jq -r '.tag_name // empty')
  pub=$(echo "$rel" | jq -r '.published_at // empty')
  body=$(echo "$rel" | jq -r '.body // ""')
  if [ "$from" = asset ]; then
    ver=$(printf '%s' "$name" | sed -E "$sedx")
    [ -n "$ver" ] || ver=$(printf '%s' "$tag" | sed -E 's/^v//')
  else
    ver=$(printf '%s' "$tag" | sed -E "$sedx")
  fi
  if [ -z "$url" ] || [ -z "$size" ] || [ -z "$ver" ]; then echo "$label: 未找到 IPA 或版本信息，跳过"; return 0; fi
  write_app "$bundle" "$ver" "$pub" "$body" "$url" "$size"
  echo "$label: $ver / $size bytes"
}

echo "== $(date '+%F %T %Z') 开始同步"

sync_latest bggRGjQaUbCoE/PiliPlus                 com.bggRGjQaUbCoE.piliplus        "PiliPlus"
sync_latest CLARATION/Feather                       com.claration.feather             "Feather"
sync_latest Dey410/PvZ-Hybrid-For-iOS                com.dey410.pvzhybrid              "PvZ Hybrid"
sync_latest Predidit/Kazumi                         com.predidit.kazumi               "Kazumi"
sync_latest GopeedLab/gopeed                        com.gopeed.gopeed                 "Gopeed"
sync_latest infinityf4p/TiebaPure-iOS                dev.infinityf4p.tiebapure         "TiebaPure"
sync_latest Rone89/cilicili                         com.rone89.cilicili               "Cilicili"
sync_latest youshen2/MeloX                          azki.moye.MeloX                   "Melox"
sync_latest Eslzzyl/Pixiv-SwiftUI                    com.eslzzyl.PixivSwiftUI          "Pixiv-SwiftUI"
sync_latest talebook/moke                           app.suyun3.test                   "Moke" 1
sync_latest breeze-project-org/Breeze               com.zephyr.breeze                 "Breeze" 1

sync_scan my-name-is-alan/iDuanJu                   com.local.STV                     "iDuanJu" 15 's/^STV-//; s/-unsigned\.ipa$//; s/^v//' asset
sync_scan POf-L/Fanqie-novel-Downloader             com.pofl.fanqienoveldownloader    "Fanqie" 10 's/^unsigned-v//; s/^v//; s/-r[0-9]+$//' tag
sync_scan luyishui/OpenReadest                      com.openreadest.app               "OpenReadest" 10 's/^v//' tag
sync_scan 829304/Yuedu-reader                       com.829304.yuedureader            "Yuedu Reader" 10 's/^free-v//; s/^v//' tag

echo "== 校验"
set +e
if jq -e '[.apps[] | select(.size == 0 or .downloadURL == null or .version == null)] | length > 0' apps.json >/dev/null 2>&1; then
  echo 'apps.json 结构异常: 存在未同步的条目' >&2
  set -e; exit 1
fi
set -e
jq empty apps.json
test "$(jq '.apps | length' apps.json)" = "15"
test "$(jq '[.apps[] | select(.developerName == "AREKERT" or .bundleIdentifier == "com.arekert.read")] | length' apps.json)" = "0"
echo 'apps.json 校验通过。'

if git diff --quiet -- apps.json; then
  echo "== 无变化，不提交"
  exit 0
fi

git add apps.json
git commit -q -m "Auto-sync Liano's ipasource apps"
if ! git push -q origin HEAD:main 2>/tmp/ipa-sync-push.err; then
  echo "== 推送被拒，尝试 rebase 后重试: $(cat /tmp/ipa-sync-push.err | head -2)"
  git pull -q --rebase origin main
  git push -q origin HEAD:main
fi
git log --oneline -1
echo "== 已推送"

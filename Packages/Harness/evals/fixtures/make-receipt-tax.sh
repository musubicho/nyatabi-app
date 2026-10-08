#!/bin/bash
# Synthetic Japanese receipts for evals/receipt-tax.ts; not real purchases.
set -euo pipefail
cd "$(dirname "$0")"
FONT="/System/Library/Fonts/Hiragino Sans GB.ttc"

receipt() {
  local out=$1; shift
  local args=() y=60
  while [ $# -gt 0 ]; do
    args+=(-gravity northwest -annotate "+48+$y" "$1")
    [ -n "$2" ] && args+=(-gravity northeast -annotate "+48+$y" "$2")
    y=$((y + 52)); shift 2
  done
  magick -size 640x$((y + 60)) xc:white -font "$FONT" -fill '#111111' -pointsize 30 "${args[@]}" -quality 90 "$out"
}

receipt receipt-tax-added.png \
  '鳥貴族 四条河原町店' '' '2026/09/22 19:40' '' '' '' \
  '生ビール ×2' '¥1,100' '焼き鳥盛り合わせ' '¥980' '枝豆' '¥420' '' '' \
  '小計' '¥2,500' '外税 10%' '¥250' '合計' '¥2,750' '' '' \
  'お預り クレジット' '¥2,750' 'VISA ************1234' ''

receipt receipt-tax-included.png \
  'ローソン 四条烏丸店' '' '2026/09/23 08:12' '' '' '' \
  'おにぎり 鮭 軽' '¥172' '緑茶 軽' '¥151' 'ビール' '¥283' '' '' \
  '合計' '¥606' '(8%対象 ¥323  内消費税 ¥23)' '' '(10%対象 ¥283  内消費税 ¥25)' '' '' '' \
  'JCB ****8812' '¥606' '軽 = 軽減税率対象' ''

receipt receipt-tax-cash.png \
  '一蘭 京都河原町店' '' '2026/09/24 13:05' '' '' '' \
  '天然とんこつラーメン ×2' '¥1,960' '' '' \
  '合計' '¥1,960' '(内消費税 10% ¥178)' '' '' '' \
  '現金' '¥2,000' 'お釣り' '¥40'
